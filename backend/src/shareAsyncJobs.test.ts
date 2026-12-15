import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  AnalysisControlError,
  trackAnalysisOperation,
  type AnalysisUsageStore,
} from "./analysisUsage.js";
import {
  createForegroundShareAnalysisReuser,
  createShareAsyncExtractionExecutor,
  formatShareAsyncJobAccepted,
  formatShareAsyncJobDetail,
  type InFlightForegroundShareAnalysis,
  isShareAsyncJobRecoverable,
  normalizeShareAsyncJobCreateInput,
  SHARE_ASYNC_JOB_STATUSES,
  ShareAsyncJobError,
  ShareAsyncJobRunner,
  ShareAsyncJobStore,
  shareAsyncJobRequestHash,
} from "./shareAsyncJobs.js";
import { shareAnalysisInputHash } from "./shareExtensionSessions.js";
import type { ApnsSendRequest, DevicePushTokenRecord } from "./apnsNotifier.js";

type StoredJobRow = {
  id: string;
  user_id: string;
  owner_subject: string | null;
  source_url: string;
  caption: string | null;
  ocr_text: string | null;
  idempotency_key: string | null;
  request_hash: string;
  status: string;
  result_payload: Record<string, unknown> | null;
  place_count: number;
  error_code: string | null;
  lease_expires_at: Date | null;
  created_at: Date;
  updated_at: Date;
};

function createInMemoryAsyncJobDb() {
  const jobs = new Map<string, StoredJobRow>();
  const placeWrites: string[] = [];

  const db = {
    async query(sql: string, values: unknown[] = []) {
      if (/\binsert\s+into\s+places\b/i.test(sql)) {
        placeWrites.push(sql);
        throw new Error("Async share jobs must NEVER auto-commit to places");
      }

      if (sql.includes("/* share-async-jobs:enqueue-idempotent */")) {
        const [userId, ownerSubject, sourceUrl, caption, ocrText, idempotencyKey, requestHash] = values as [
          string,
          string | null,
          string,
          string | null,
          string | null,
          string,
          string,
        ];
        for (const existing of jobs.values()) {
          if (existing.user_id === userId && existing.idempotency_key === idempotencyKey) {
            return { rows: [], rowCount: 0 };
          }
        }
        const now = new Date();
        const row: StoredJobRow = {
          id: randomUUID(),
          user_id: userId,
          owner_subject: ownerSubject,
          source_url: sourceUrl,
          caption,
          ocr_text: ocrText,
          idempotency_key: idempotencyKey,
          request_hash: requestHash,
          status: "queued",
          result_payload: null,
          place_count: 0,
          error_code: null,
          lease_expires_at: null,
          created_at: now,
          updated_at: now,
        };
        jobs.set(row.id, row);
        return { rows: [{ ...row }], rowCount: 1 };
      }

      if (sql.includes("/* share-async-jobs:lookup-idempotent */")) {
        const [userId, idempotencyKey] = values as [string, string];
        const match = [...jobs.values()].find(
          (row) => row.user_id === userId && row.idempotency_key === idempotencyKey,
        );
        return { rows: match ? [{ ...match }] : [], rowCount: match ? 1 : 0 };
      }

      if (sql.includes("/* share-async-jobs:lookup-recent */")) {
        const [userId, requestHash, cutoff] = values as [string, string, Date];
        const matches = [...jobs.values()]
          .filter(
            (row) =>
              row.user_id === userId
              && row.request_hash === requestHash
              && ["queued", "processing", "ready_for_review"].includes(row.status)
              && row.created_at.getTime() >= cutoff.getTime(),
          )
          .sort((a, b) => b.created_at.getTime() - a.created_at.getTime());
        return { rows: matches[0] ? [{ ...matches[0] }] : [], rowCount: matches[0] ? 1 : 0 };
      }

      if (sql.includes("/* share-async-jobs:enqueue */")) {
        const [userId, ownerSubject, sourceUrl, caption, ocrText, requestHash] = values as [
          string,
          string | null,
          string,
          string | null,
          string | null,
          string,
        ];
        const now = new Date();
        const row: StoredJobRow = {
          id: randomUUID(),
          user_id: userId,
          owner_subject: ownerSubject,
          source_url: sourceUrl,
          caption,
          ocr_text: ocrText,
          idempotency_key: null,
          request_hash: requestHash,
          status: "queued",
          result_payload: null,
          place_count: 0,
          error_code: null,
          lease_expires_at: null,
          created_at: now,
          updated_at: now,
        };
        jobs.set(row.id, row);
        return { rows: [{ ...row }], rowCount: 1 };
      }

      if (sql.includes("/* share-async-jobs:mark-processing */")) {
        const [jobId, leaseExpiresAt, now] = values as [string, Date, Date];
        const row = jobs.get(jobId);
        if (!row) return { rows: [], rowCount: 0 };
        const canClaim = row.status === "queued"
          || (row.status === "processing"
            && (row.lease_expires_at === null || row.lease_expires_at.getTime() <= now.getTime()));
        if (!canClaim) return { rows: [], rowCount: 0 };
        row.status = "processing";
        row.lease_expires_at = leaseExpiresAt;
        row.updated_at = now;
        return { rows: [{ id: row.id }], rowCount: 1 };
      }

      if (sql.includes("/* share-async-jobs:list-recoverable */")) {
        const [now, limit] = values as [Date, number];
        const matches = [...jobs.values()]
          .filter(
            (row) =>
              row.status === "queued"
              || (row.status === "processing"
                && (row.lease_expires_at === null || row.lease_expires_at.getTime() <= now.getTime())),
          )
          .sort((a, b) => a.created_at.getTime() - b.created_at.getTime() || a.id.localeCompare(b.id))
          .slice(0, limit);
        return { rows: matches.map((row) => ({ ...row })), rowCount: matches.length };
      }

      if (sql.includes("/* share-async-jobs:mark-ready */")) {
        const [jobId, serializedPayload, placeCount] = values as [string, string, number];
        const row = jobs.get(jobId);
        if (!row || !["queued", "processing"].includes(row.status)) {
          return { rows: [], rowCount: 0 };
        }
        row.status = "ready_for_review";
        row.result_payload = JSON.parse(serializedPayload);
        row.place_count = placeCount;
        row.error_code = null;
        row.lease_expires_at = null;
        row.updated_at = new Date();
        return { rows: [{ ...row }], rowCount: 1 };
      }

      if (sql.includes("/* share-async-jobs:mark-failed */")) {
        const [jobId, errorCode] = values as [string, string];
        const row = jobs.get(jobId);
        if (!row || !["queued", "processing"].includes(row.status)) {
          return { rows: [], rowCount: 0 };
        }
        row.status = "failed";
        row.error_code = errorCode;
        row.lease_expires_at = null;
        row.updated_at = new Date();
        return { rows: [{ ...row }], rowCount: 1 };
      }

      if (sql.includes("/* share-async-jobs:get-owner */")) {
        const [jobId, userId] = values as [string, string];
        const row = jobs.get(jobId);
        if (!row || row.user_id !== userId) return { rows: [], rowCount: 0 };
        return { rows: [{ ...row }], rowCount: 1 };
      }

      throw new Error(`Unexpected SQL in test DB: ${sql}`);
    },
  };

  return { db, jobs, placeWrites };
}

test("normalizeShareAsyncJobCreateInput accepts supported social URLs and rejects invalid inputs", () => {
  const validUrls = [
    "https://www.instagram.com/reel/ABC123/",
    "https://www.threads.net/@savvysave_/post/xyz",
    "https://www.threads.com/@savvysave_/post/xyz",
    "https://www.xiaohongshu.com/explore/123",
    "https://xhslink.com/o/abc",
    "https://v.douyin.com/abc/",
    "https://www.iesdouyin.com/share/video/123",
    "https://m.dianping.com/shop/123",
    "https://twitter.com/user/status/123",
  ];
  for (const url of validUrls) {
    const parsed = normalizeShareAsyncJobCreateInput({ source_url: url, caption: "台北拉麵" });
    assert.ok(parsed.sourceUrl.startsWith("https://"));
  }

  const twitter = normalizeShareAsyncJobCreateInput({ source_url: "https://twitter.com/a/status/1" });
  assert.equal(twitter.sourceUrl, "https://x.com/a/status/1");

  const withHeaderKey = normalizeShareAsyncJobCreateInput(
    { sourceUrl: "https://www.instagram.com/p/123/", caption: "great" },
    "req-key-001",
  );
  assert.equal(withHeaderKey.idempotencyKey, "req-key-001");

  assert.throws(() => normalizeShareAsyncJobCreateInput({ source_url: "http://instagram.com/p/1" }), ShareAsyncJobError);
  assert.throws(() => normalizeShareAsyncJobCreateInput({ source_url: "https://127.0.0.1/p/1" }), ShareAsyncJobError);
  assert.throws(() => normalizeShareAsyncJobCreateInput({ source_url: "https://evil.example/p/1" }), ShareAsyncJobError);
  assert.throws(() => normalizeShareAsyncJobCreateInput({ source_url: "https://instagram.com:8443/p/1" }), ShareAsyncJobError);
  assert.throws(
    () => normalizeShareAsyncJobCreateInput({ source_url: "https://instagram.com/p/1", idempotency_key: "a" }, "b"),
    /Conflicting idempotency_key/,
  );
  assert.throws(
    () => normalizeShareAsyncJobCreateInput({ source_url: "https://instagram.com/p/1", unknown: true }),
    /Unsupported field/,
  );
});

test("async job lifecycle: 202 queued -> processing -> ready_for_review, APNs push, stale token prune, zero places writes", async () => {
  const { db, placeWrites } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);
  const removedTokens: Array<{ userId: string; token: string }> = [];
  const sentPushes: ApnsSendRequest[] = [];
  const validToken = "a".repeat(64);
  const staleToken = "b".repeat(64);

  const tokens: DevicePushTokenRecord[] = [
    { userId: "did:privy:alice", deviceToken: validToken, platform: "ios", environment: "production", updatedAt: null },
    { userId: "did:privy:alice", deviceToken: staleToken, platform: "ios", environment: "sandbox", updatedAt: null },
  ];

  const runner = new ShareAsyncJobRunner({
    store,
    timeoutMs: 5_000,
    logger: () => {},
    pushTokenStore: {
      async listForUser(userId) {
        return tokens.filter((t) => t.userId === userId);
      },
      async remove(userId, token) {
        removedTokens.push({ userId, token });
        return true;
      },
    },
    apnsNotifier: {
      async send(req) {
        sentPushes.push(req);
        if (req.deviceToken === staleToken) {
          return { ok: false, status: "invalid_token", statusCode: 410, reason: "Unregistered" };
        }
        return { ok: true, status: "sent", statusCode: 200 };
      },
    },
    executeExtraction: async () => ({
      owner_subject: "did:privy:alice",
      candidates: [
        { name: "阿城鵝肉", googlePlaceId: "ChIJ_1" },
        { name: "興波咖啡", googlePlaceId: "ChIJ_2" },
        { name: "阜杭豆漿", googlePlaceId: "ChIJ_3" },
      ],
      receipt: { status: "recovered" },
      suggestedActions: ["review"],
    }),
  });

  const input = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/TAIPEI_TOP3/",
    caption: "台北必吃三家店",
    idempotency_key: "share-ext-001",
  });
  const enqueued = await store.enqueue("did:privy:alice", input);
  assert.equal(enqueued.deduped, false);
  assert.deepEqual(formatShareAsyncJobAccepted(enqueued.job, enqueued.deduped), {
    jobId: enqueued.job.id,
    status: "queued",
  });

  // Run background job deterministically
  await runner.runJob(enqueued.job, input);

  // Owner reads ready_for_review result
  const ownerJob = await store.getForOwner(enqueued.job.id, "did:privy:alice");
  assert.ok(ownerJob);
  assert.equal(ownerJob.status, "ready_for_review");
  assert.equal(ownerJob.placeCount, 3);
  assert.equal(ownerJob.errorCode, null);

  const detail = formatShareAsyncJobDetail(ownerJob);
  assert.equal(detail.jobId, enqueued.job.id);
  assert.equal(detail.status, "ready_for_review");
  assert.equal(detail.placeCount, 3);
  assert.equal((detail.candidates as unknown[]).length, 3);
  assert.equal(detail.deepLink, `savvy://review-job/${enqueued.job.id}`);

  // Auth isolation: User B cannot read User A's job
  const otherUserJob = await store.getForOwner(enqueued.job.id, "did:privy:bob");
  assert.equal(otherUserJob, null);
  assert.equal(await store.getForOwner("not-a-uuid", "did:privy:alice"), null);

  // APNs notifications sent with explicit confirmation copy + stale token pruned
  assert.equal(sentPushes.length, 2);
  assert.equal(sentPushes[0].payload.aps.alert.body, "這篇 3 家店已解析完成，點此確認釘上地圖");
  assert.equal(sentPushes[0].payload.deepLink, `savvy://review-job/${enqueued.job.id}`);
  assert.deepEqual(removedTokens, [{ userId: "did:privy:alice", token: staleToken }]);

  // Explicit confirmation boundary: zero writes to places table
  assert.equal(placeWrites.length, 0);
});

test("async job runner captures timeout and provider failures as status='failed' without crashing", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);
  const input = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/SLOW/",
  });

  // Timeout case
  const slowJob = (await store.enqueue("did:privy:alice", { ...input, idempotencyKey: "slow-1" })).job;
  const timeoutRunner = new ShareAsyncJobRunner({
    store,
    timeoutMs: 25,
    logger: () => {},
    executeExtraction: async ({ signal }) => {
      await new Promise((resolve) => {
        const t = setTimeout(resolve, 500);
        signal.addEventListener("abort", () => {
          clearTimeout(t);
          resolve(undefined);
        }, { once: true });
      });
      return { candidates: [] };
    },
  });
  await timeoutRunner.runJob(slowJob, input);
  const failedTimeout = await store.getForOwner(slowJob.id, "did:privy:alice");
  assert.equal(failedTimeout?.status, "failed");
  assert.equal(failedTimeout?.errorCode, "timeout");

  // Provider 502 failure case
  const providerJob = (await store.enqueue("did:privy:alice", { ...input, idempotencyKey: "prov-1" })).job;
  const providerRunner = new ShareAsyncJobRunner({
    store,
    timeoutMs: 1_000,
    logger: () => {},
    executeExtraction: async () => {
      const err = Object.assign(new Error("Upstream unavailable"), { status: 502 });
      throw err;
    },
  });
  await providerRunner.runJob(providerJob, input);
  const failedProvider = await store.getForOwner(providerJob.id, "did:privy:alice");
  assert.equal(failedProvider?.status, "failed");
  assert.equal(failedProvider?.errorCode, "provider_failure");
});

test("async job enqueue deduplicates explicit idempotency keys, rejects key reuse with different input (409), and deduplicates rapid retries", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);

  const inputA = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/p/DEDUP1/",
    caption: "first",
    idempotency_key: "idem-1",
  });
  const first = await store.enqueue("did:privy:alice", inputA);
  assert.equal(first.deduped, false);

  const retrySame = await store.enqueue("did:privy:alice", inputA);
  assert.equal(retrySame.deduped, true);
  assert.equal(retrySame.job.id, first.job.id);
  assert.equal(formatShareAsyncJobAccepted(retrySame.job, true).deduped, true);

  // Different input with same idempotency_key -> 409 conflict
  const inputDifferent = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/p/DEDUP2/",
    caption: "second",
    idempotency_key: "idem-1",
  });
  await assert.rejects(
    () => store.enqueue("did:privy:alice", inputDifferent),
    (err: unknown) => err instanceof ShareAsyncJobError && err.status === 409 && err.code === "idempotency_conflict",
  );

  // Another user can safely use the same idempotency_key (user-scoped uniqueness)
  const bob = await store.enqueue("did:privy:bob", inputA);
  assert.equal(bob.deduped, false);
  assert.notEqual(bob.job.id, first.job.id);

  // Rapid retry without explicit idempotency_key deduplicates within window
  const rapidInput = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.xiaohongshu.com/explore/999",
    caption: "shanghai cafe",
  });
  const t0 = new Date();
  const r1 = await store.enqueue("did:privy:alice", rapidInput, { now: t0, dedupWindowMs: 60_000 });
  const r2 = await store.enqueue("did:privy:alice", rapidInput, {
    now: new Date(t0.getTime() + 10_000),
    dedupWindowMs: 60_000,
  });
  assert.equal(r1.deduped, false);
  assert.equal(r2.deduped, true);
  assert.equal(r2.job.id, r1.job.id);

  // After dedup window expires, a new job is enqueued
  const r3 = await store.enqueue("did:privy:alice", rapidInput, {
    now: new Date(t0.getTime() + 120_000),
    dedupWindowMs: 60_000,
  });
  assert.equal(r3.deduped, false);
  assert.notEqual(r3.job.id, r1.job.id);
});

test("property invariant: terminal job states cannot transition backward and requestHash is deterministic", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);

  for (const i of [0, 1, 2, 3, 4]) {
    const input = normalizeShareAsyncJobCreateInput({
      source_url: `https://www.instagram.com/reel/PROP_${i}/`,
      caption: `caption ${i}`,
    });
    assert.equal(shareAsyncJobRequestHash(input), shareAsyncJobRequestHash({ ...input }));

    const { job } = await store.enqueue("did:privy:alice", { ...input, idempotencyKey: `prop-${i}` });
    assert.ok(SHARE_ASYNC_JOB_STATUSES.includes(job.status));
    assert.equal(await store.markProcessing(job.id), true);
    assert.equal(await store.markProcessing(job.id), false, "queued->processing transition must be one-shot");

    if (i % 2 === 0) {
      const ready = await store.markReadyForReview(job.id, { candidates: [{ name: `Place ${i}` }] }, 1);
      assert.equal(ready?.status, "ready_for_review");
      assert.equal(await store.markFailed(job.id, "late_error"), null, "ready_for_review is terminal");
      assert.equal(await store.markProcessing(job.id), false, "ready_for_review cannot revert to processing");
    } else {
      const failed = await store.markFailed(job.id, "timeout");
      assert.equal(failed?.status, "failed");
      assert.equal(await store.markReadyForReview(job.id, { candidates: [] }, 0), null, "failed is terminal");
      assert.equal(await store.markProcessing(job.id), false, "failed cannot revert to processing");
    }
  }
});

test("server routes and SQL migration wire async jobs and push tokens with proper auth and RLS", () => {
  const serverSource = readFileSync(new URL("../src/server.ts", import.meta.url), "utf8");
  const authGate = serverSource.indexOf("const userId = await resolveUserId(request);");
  assert.ok(authGate > 0);
  assert.ok(
    serverSource.indexOf('resource === "devices" && id === "push-token"') > authGate,
    "push token route must be auth-scoped after resolveUserId",
  );
  assert.match(serverSource, /resource === "share-extension" && id === "async-jobs"/);
  assert.match(serverSource, /formatShareAsyncJobAccepted\(job, deduped\), 202/);
  assert.match(serverSource, /shareAsyncJobStore\.getForOwner\(segments\[0\], userId\)/);
  assert.match(serverSource, /createShareAsyncExtractionExecutor\(\{\s*analysisUsageStore,/);
  assert.match(serverSource, /shareAsyncJobRunner\.startRecoveryLoop\(\)/);
  assert.match(serverSource, /shareAsyncJobRunner\.shouldScheduleRecovered\(job\)/);

  const asyncJobsSource = readFileSync(new URL("../src/shareAsyncJobs.ts", import.meta.url), "utf8");
  assert.match(
    asyncJobsSource,
    /provenance:\s*context\?\.provenance\s*\?\?\s*\{\s*kind:\s*"owner_private"\s*\}/,
    "async extraction must preserve fail-closed L0 cache provenance",
  );
  assert.match(
    asyncJobsSource,
    /withAnalysisUsage\(\s*deps\.analysisUsageStore,\s*userId,\s*analysisId,/,
    "async extraction must run recovery inside withAnalysisUsage",
  );

  const migration = readFileSync(
    new URL("../../supabase/migrations/20260820010000_share_async_jobs_and_push_tokens.sql", import.meta.url),
    "utf8",
  );
  assert.match(migration, /create table if not exists public\.share_extension_async_jobs/i);
  assert.match(migration, /\bocr_text text\b/i);
  assert.match(migration, /\blease_expires_at timestamptz\b/i);
  assert.match(migration, /idx_share_extension_async_jobs_recoverable/i);
  assert.match(migration, /'queued', 'processing', 'ready_for_review', 'failed'/i);
  assert.match(migration, /create table if not exists public\.device_push_tokens/i);
  assert.match(migration, /unique \(user_id, device_token\)/i);
  assert.match(migration, /alter table public\.share_extension_async_jobs enable row level security/i);
  assert.match(migration, /alter table public\.device_push_tokens enable row level security/i);
});

test("overlord hardening rejects conflicting idempotency aliases and control/NUL chars in URL, caption, and ocr_text", () => {
  assert.throws(
    () => normalizeShareAsyncJobCreateInput({
      source_url: "https://instagram.com/p/abc",
      idempotency_key: "key-one",
      idempotencyKey: "key-two",
    }),
    (err: unknown) => err instanceof ShareAsyncJobError && err.status === 400,
  );

  for (const badUrl of [
    "https://insta\r\ngram.com/p/abc",
    "https://instagram.com/p/abc\r\nX-Injected: 1",
    "https://instagram.com/p/abc\tinjected",
    "https://instagram.com/p/abc\u0000evil",
  ]) {
    assert.throws(
      () => normalizeShareAsyncJobCreateInput({ source_url: badUrl }),
      (err: unknown) => err instanceof ShareAsyncJobError && err.status === 400,
      `Must reject control-char URL: ${JSON.stringify(badUrl)}`,
    );
  }

  assert.throws(
    () => normalizeShareAsyncJobCreateInput({
      source_url: "https://instagram.com/p/abc",
      caption: "safe\u0000nul",
    }),
    (err: unknown) => err instanceof ShareAsyncJobError && err.status === 400,
  );
  assert.throws(
    () => normalizeShareAsyncJobCreateInput({
      source_url: "https://instagram.com/p/abc",
      ocr_text: "safe\u0000nul",
    }),
    (err: unknown) => err instanceof ShareAsyncJobError && err.status === 400,
  );
});

function createMockAnalysisUsageStore(options: {
  dailyAnalysisLimit?: number;
  maxReservations?: number;
} = {}) {
  const sessions = new Map<string, { userId: string; finished: boolean; outcome: string | null }>();
  const reservations: Array<{ userId: string; id: string; operation: string; settled: string | null }> = [];
  let dailyCount = 0;

  const store = {
    async start(userId: string, id: string, _clientEventsExpected = true, mustCreate = false): Promise<string> {
      const existing = sessions.get(id);
      if (existing) {
        if (existing.userId !== userId) {
          throw new AnalysisControlError(404, "analysis_not_found", "Analysis not found");
        }
        if (mustCreate) {
          throw new AnalysisControlError(409, "analysis_conflict", "Analysis identifier is already in use");
        }
        if (existing.finished) {
          throw new AnalysisControlError(409, "analysis_closed", "Analysis is already complete");
        }
        return id;
      }
      if (options.dailyAnalysisLimit !== undefined && dailyCount >= options.dailyAnalysisLimit) {
        throw new AnalysisControlError(429, "analysis_limit_exceeded", "Daily analysis limit reached");
      }
      dailyCount += 1;
      sessions.set(id, { userId, finished: false, outcome: null });
      return id;
    },
    async reserve(userId: string, id: string, input: { operation: string }): Promise<string> {
      const session = sessions.get(id);
      if (!session || session.userId !== userId) {
        throw new AnalysisControlError(404, "analysis_not_found", "Analysis not found");
      }
      if (session.finished) {
        throw new AnalysisControlError(409, "analysis_closed", "Analysis is already complete");
      }
      if (options.maxReservations !== undefined && reservations.length >= options.maxReservations) {
        throw new AnalysisControlError(429, "analysis_limit_exceeded", "Analysis usage limit reached");
      }
      const eventId = `evt-${reservations.length + 1}`;
      reservations.push({ userId, id, operation: input.operation, settled: null });
      return eventId;
    },
    async settle(_userId: string, _id: string, eventId: string, _input: unknown, outcome: string): Promise<void> {
      const idx = Number(eventId.replace("evt-", "")) - 1;
      if (reservations[idx]) reservations[idx].settled = outcome;
    },
    async finish(userId: string, id: string, outcome: string): Promise<void> {
      const session = sessions.get(id);
      if (!session || session.userId !== userId) {
        throw new AnalysisControlError(404, "analysis_not_found", "Analysis not found");
      }
      if (!session.finished) {
        session.finished = true;
        session.outcome = outcome;
      }
    },
  };

  return {
    store: store as unknown as AnalysisUsageStore,
    sessions,
    reservations,
  };
}

test("async extraction executor propagates withAnalysisUsage context, enforces daily/budget limits, and closes sessions", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const jobStore = new ShareAsyncJobStore(db);
  const usage = createMockAnalysisUsageStore({ dailyAnalysisLimit: 1, maxReservations: 2 });
  let recoveryCalls = 0;

  const executor = createShareAsyncExtractionExecutor({
    analysisUsageStore: usage.store,
    ownerCacheForUser: () => ({ get: async () => undefined, set: async () => {} } as never),
    publicCache: { get: async () => undefined, set: async () => {} } as never,
    search: async () => [],
    lookupSavedPlaceIds: async () => undefined,
    runRecovery: async (input) => {
      recoveryCalls += 1;
      assert.equal(input.ocrText, "OCR menu text");
      // Simulate a metered provider call inside recovery
      await trackAnalysisOperation({ operation: "google_places" }, async () => ({ ok: true }));
      return {
        candidates: [{ name: "阿城鵝肉", address: "Taipei", confidence: 0.9, evidence: [] }],
        receipt: { status: "recovered", steps: [] },
      } as never;
    },
  });

  const runner = new ShareAsyncJobRunner({
    store: jobStore,
    executeExtraction: executor,
    logger: () => {},
  });

  // Job 1 succeeds under metered analysis session and closes cleanly
  const input1 = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/METERED_1/",
    caption: "Taipei eats",
    ocr_text: "OCR menu text",
    idempotency_key: "metered-1",
  });
  const first = await jobStore.enqueue("did:privy:alice", input1);
  await runner.runJob(first.job, input1);

  const firstDone = await jobStore.getForOwner(first.job.id, "did:privy:alice");
  assert.equal(firstDone?.status, "ready_for_review");
  assert.equal(firstDone?.placeCount, 1);
  assert.equal(recoveryCalls, 1);
  assert.equal(usage.reservations.length, 1);
  assert.equal(usage.reservations[0]?.id, first.job.id);
  assert.equal(usage.reservations[0]?.operation, "google_places");
  assert.equal(usage.reservations[0]?.settled, "success");
  assert.deepEqual(usage.sessions.get(first.job.id), {
    userId: "did:privy:alice",
    finished: true,
    outcome: "review_candidate",
  });

  // Job 2 with fresh idempotency_key hits daily analysis limit (429) -> fails cleanly, recovery never runs
  const input2 = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/METERED_2/",
    idempotency_key: "metered-2",
  });
  const second = await jobStore.enqueue("did:privy:alice", input2);
  await runner.runJob(second.job, input2);

  const secondDone = await jobStore.getForOwner(second.job.id, "did:privy:alice");
  assert.equal(secondDone?.status, "failed");
  assert.equal(secondDone?.errorCode, "analysis_limit_exceeded");
  assert.equal(recoveryCalls, 1, "limit-exceeded job must not invoke provider recovery");
  assert.equal(usage.sessions.has(second.job.id), false, "rejected start must not leak a session");

  // Job 3 hits per-operation budget cap mid-recovery -> session closes as failed (no leak) & job fails
  const capUsage = createMockAnalysisUsageStore({ dailyAnalysisLimit: 5, maxReservations: 0 });
  const capExecutor = createShareAsyncExtractionExecutor({
    analysisUsageStore: capUsage.store,
    ownerCacheForUser: () => ({ get: async () => undefined, set: async () => {} } as never),
    publicCache: { get: async () => undefined, set: async () => {} } as never,
    search: async () => [],
    lookupSavedPlaceIds: async () => undefined,
    runRecovery: async () => {
      await trackAnalysisOperation({ operation: "google_places" }, async () => ({ ok: true }));
      return { candidates: [], receipt: { status: "recovered", steps: [] } } as never;
    },
  });
  const capRunner = new ShareAsyncJobRunner({
    store: jobStore,
    executeExtraction: capExecutor,
    logger: () => {},
  });
  const input3 = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/METERED_3/",
    idempotency_key: "metered-3",
  });
  const third = await jobStore.enqueue("did:privy:alice", input3);
  await capRunner.runJob(third.job, input3);

  const thirdDone = await jobStore.getForOwner(third.job.id, "did:privy:alice");
  assert.equal(thirdDone?.status, "failed");
  assert.equal(thirdDone?.errorCode, "analysis_limit_exceeded");
  assert.deepEqual(capUsage.sessions.get(third.job.id), {
    userId: "did:privy:alice",
    finished: true,
    outcome: "failed",
  });
});

test("process restart recovery persists OCR input and reclaims queued and expired-lease processing jobs", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);
  let clockMs = Date.parse("2026-12-14T12:00:00Z");
  const now = () => new Date(clockMs);

  // 1. Enqueue two jobs with OCR text, simulating backend crash before completion:
  //    - jobQueued never started processing
  //    - jobStaleProcessing was claimed with a 30s lease and process crashed mid-flight
  //    - jobActiveProcessing has a valid (unexpired) lease
  const queuedInput = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/RESTART_QUEUED/",
    caption: "Queued caption",
    ocr_text: "Queued OCR shop sign",
    idempotency_key: "restart-queued",
  });
  const staleInput = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/RESTART_STALE/",
    caption: "Stale caption",
    ocr_text: "Stale OCR menu",
    idempotency_key: "restart-stale",
  });
  const activeInput = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/RESTART_ACTIVE/",
    caption: "Active caption",
    ocr_text: "Active OCR text",
    idempotency_key: "restart-active",
  });

  const jobQueued = (await store.enqueue("did:privy:alice", queuedInput)).job;
  const jobStale = (await store.enqueue("did:privy:alice", staleInput)).job;
  const jobActive = (await store.enqueue("did:privy:alice", activeInput)).job;

  assert.equal(jobQueued.ocrText, "Queued OCR shop sign");
  assert.equal(jobStale.ocrText, "Stale OCR menu");

  // Claim jobStale at t=0 with 30s lease, and jobActive at t=25s with 60s lease
  assert.equal(await store.markProcessing(jobStale.id, { leaseMs: 30_000, now: new Date(clockMs) }), true);
  assert.equal(await store.markProcessing(jobStale.id, { leaseMs: 30_000, now: new Date(clockMs + 10_000) }), false, "active lease cannot be double-claimed");
  assert.equal(await store.markProcessing(jobActive.id, { leaseMs: 60_000, now: new Date(clockMs + 25_000) }), true);

  // Advance clock to t=35s: jobStale lease (t=30s) is expired, jobActive lease (t=85s) is still active
  clockMs += 35_000;

  const staleSnapshot = await store.getForOwner(jobStale.id, "did:privy:alice");
  const activeSnapshot = await store.getForOwner(jobActive.id, "did:privy:alice");
  assert.ok(staleSnapshot && activeSnapshot);
  assert.equal(isShareAsyncJobRecoverable(jobQueued, now()), true);
  assert.equal(isShareAsyncJobRecoverable(staleSnapshot, now()), true);
  assert.equal(isShareAsyncJobRecoverable(activeSnapshot, now()), false);

  const seenExecutions: Array<{ jobId: string; caption?: string; ocrText?: string }> = [];
  const restartedRunner = new ShareAsyncJobRunner({
    store,
    leaseMs: 30_000,
    now,
    logger: () => {},
    executeExtraction: async ({ jobId, caption, ocrText }) => {
      seenExecutions.push({ jobId, caption, ocrText });
      return {
        candidates: [{ name: `Recovered ${ocrText}` }],
        receipt: { status: "recovered" },
      };
    },
  });

  const recoveredCount = await restartedRunner.recoverPendingJobs();
  assert.equal(recoveredCount, 2, "must recover both queued and expired-lease processing jobs, skipping active lease");
  assert.deepEqual(
    seenExecutions.sort((a, b) => a.jobId.localeCompare(b.jobId)),
    [
      { jobId: jobQueued.id, caption: "Queued caption", ocrText: "Queued OCR shop sign" },
      { jobId: jobStale.id, caption: "Stale caption", ocrText: "Stale OCR menu" },
    ].sort((a, b) => a.jobId.localeCompare(b.jobId)),
  );

  const queuedAfter = await store.getForOwner(jobQueued.id, "did:privy:alice");
  const staleAfter = await store.getForOwner(jobStale.id, "did:privy:alice");
  const activeAfter = await store.getForOwner(jobActive.id, "did:privy:alice");
  assert.equal(queuedAfter?.status, "ready_for_review");
  assert.equal(queuedAfter?.leaseExpiresAt, null);
  assert.equal(staleAfter?.status, "ready_for_review");
  assert.equal(staleAfter?.leaseExpiresAt, null);
  assert.equal(activeAfter?.status, "processing", "unexpired active lease must not be interrupted");
  assert.equal(restartedRunner.shouldScheduleRecovered(queuedAfter!), false);
});

test("async extraction preserves Privy ownerSubject distinct from internal profile userId across enqueue and restart recovery", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);
  const internalProfileId = "profile_01J_INTERNAL";
  const privyOwnerSubject = "did:privy:cly_subject_42";

  const fakeUsageStore = {
    async start() {
      return {
        limitsEnabled: true,
        tier: "free",
        usedToday: 1,
        dailyLimit: 20,
        remainingToday: 19,
        dayKey: "2026-08-20",
        analysisBudgetUsd: 1,
        dailyAccountBudgetUsd: 5,
        dailyGlobalBudgetUsd: 50,
      };
    },
    async reserveOperation() {},
    async finish() {},
  } as unknown as AnalysisUsageStore;

  const executor = createShareAsyncExtractionExecutor({
    analysisUsageStore: fakeUsageStore,
    ownerCacheForUser: () => ({
      async load() {
        return null;
      },
      async save() {},
    }),
    publicCache: {
      async lookup() {
        return null;
      },
      async store() {},
    } as never,
    search: {} as never,
    lookupSavedPlaceIds: async () => new Set<string>(),
    runRecovery: async () => ({
      candidates: [
        {
          name: "Ramen Nagi",
          address: "Tokyo",
          category: "Restaurant",
          latitude: 35.69,
          longitude: 139.7,
          confidence: 0.9,
          evidence: [],
        },
      ],
      receipt: {
        status: "review_candidate",
        sourceUrl: "https://www.instagram.com/reel/SUBJECT1/",
        sourcePlatform: "instagram",
      },
    } as never),
  });

  const input = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/SUBJECT1/",
    caption: "Ramen Nagi",
    idempotency_key: "subject-preserve-1",
  });
  const { job } = await store.enqueue(internalProfileId, input, { ownerSubject: privyOwnerSubject });
  assert.equal(job.userId, internalProfileId);
  assert.equal(job.ownerSubject, privyOwnerSubject);

  const runner = new ShareAsyncJobRunner({
    store,
    executeExtraction: executor,
    logger: () => {},
  });
  assert.equal(await runner.recoverPendingJobs(), 1);

  const completed = await store.getForOwner(job.id, internalProfileId);
  assert.equal(completed?.status, "ready_for_review");
  assert.equal(completed?.resultPayload?.owner_subject, privyOwnerSubject);
  assert.notEqual(completed?.resultPayload?.owner_subject, internalProfileId);
});

test("foreground handoff reuses in-flight and completed foreground analysis without consuming a second allowance", async () => {
  const { db } = createInMemoryAsyncJobDb();
  const store = new ShareAsyncJobStore(db);
  const capUsage = createMockAnalysisUsageStore({ dailyAnalysisLimit: 1 });
  const pushStore = {
    async listForUser(userId: string): Promise<DevicePushTokenRecord[]> {
      return userId === "did:privy:alice"
        ? [{ userId, deviceToken: "c".repeat(64), platform: "ios", environment: "production", updatedAt: null }]
        : [];
    },
    async remove() {
      return true;
    },
  };
  const sentNotifications: ApnsSendRequest[] = [];
  const apnsNotifier = {
    async send(req: ApnsSendRequest) {
      sentNotifications.push(req);
      return { ok: true, status: "sent" as const, statusCode: 200 };
    },
  };

  const foregroundId = randomUUID().toLowerCase();
  await capUsage.store.start("did:privy:alice", foregroundId, false, true);

  let resolveForeground!: (value: Record<string, unknown>) => void;
  const foregroundPromise = new Promise<Record<string, unknown>>((resolve) => {
    resolveForeground = resolve;
  });
  const inFlight = new Map<string, InFlightForegroundShareAnalysis>([
    [`did:privy:alice:${foregroundId}`, {
      userId: "did:privy:alice",
      sessionId: randomUUID(),
      analysisId: foregroundId,
      requestHash: shareAnalysisInputHash({
        sourceUrl: "https://instagram.com/reel/LAST_QUOTA/",
        caption: "",
      }),
      sourceUrl: "https://instagram.com/reel/LAST_QUOTA/",
      caption: "",
      promise: foregroundPromise,
    }],
  ]);

  let recoveryCalls = 0;
  const executor = createShareAsyncExtractionExecutor({
    analysisUsageStore: capUsage.store,
    ownerCacheForUser: () => ({ async load() { return null; }, async save() {} }),
    publicCache: { async lookup() { return null; }, async store() {} } as never,
    search: {} as never,
    lookupSavedPlaceIds: async () => new Set<string>(),
    runRecovery: async () => {
      recoveryCalls += 1;
      throw new Error("runRecovery must not run when foreground analysis is reused");
    },
    reuseForegroundAnalysis: createForegroundShareAnalysisReuser({
      inFlight,
      findOwnerAnalysis: async () => null,
    }),
  });

  const runner = new ShareAsyncJobRunner({
    store,
    executeExtraction: executor,
    pushTokenStore: pushStore,
    apnsNotifier,
    logger: () => {},
  });

  const input = normalizeShareAsyncJobCreateInput({
    source_url: "https://www.instagram.com/reel/LAST_QUOTA/",
    idempotency_key: foregroundId,
    foreground_analysis_id: foregroundId,
  });
  assert.equal(input.foregroundAnalysisId, foregroundId);

  const { job } = await store.enqueue("did:privy:alice", input);
  const runPromise = runner.runJob(job, input);
  await new Promise((resolve) => setTimeout(resolve, 15));

  const foregroundPayload = {
    owner_subject: "did:privy:alice",
    candidates: [{ name: "Sushi Sawada", address: "Tokyo" }],
    receipt: { status: "review_candidate" },
  };
  await capUsage.store.finish("did:privy:alice", foregroundId, "review_candidate", []);
  resolveForeground(foregroundPayload);
  await runPromise;

  const done = await store.getForOwner(job.id, "did:privy:alice");
  assert.equal(done?.status, "ready_for_review", "last-allowance background job must succeed via foreground reuse");
  assert.equal(done?.placeCount, 1);
  assert.deepEqual(done?.resultPayload, foregroundPayload);
  assert.equal(recoveryCalls, 0);
  assert.equal(capUsage.sessions.size, 1, "only the foreground analysis session may exist");
  assert.equal(sentNotifications.length, 1, "completion push must still fire");

  // Also test DB-persisted completed foreground analysis reuse (e.g. finished before async job starts)
  const completedId = randomUUID().toLowerCase();
  const completedUrl = "https://instagram.com/reel/ALREADY_DONE/";
  const completedExecutor = createShareAsyncExtractionExecutor({
    analysisUsageStore: capUsage.store,
    ownerCacheForUser: () => ({ async load() { return null; }, async save() {} }),
    publicCache: { async lookup() { return null; }, async store() {} } as never,
    search: {} as never,
    lookupSavedPlaceIds: async () => new Set<string>(),
    runRecovery: async () => {
      recoveryCalls += 1;
      throw new Error("runRecovery must not run when DB foreground analysis completed");
    },
    reuseForegroundAnalysis: createForegroundShareAnalysisReuser({
      inFlight: new Map(),
      findOwnerAnalysis: async (userId, id) => (
        userId === "did:privy:alice" && id === completedId
          ? {
            sessionId: randomUUID(),
            requestHash: shareAnalysisInputHash({ sourceUrl: completedUrl, caption: "" }),
            status: "completed",
            response: foregroundPayload,
          }
          : null
      ),
    }),
  });
  const dbInput = normalizeShareAsyncJobCreateInput({
    source_url: completedUrl,
    idempotency_key: completedId,
  });
  const dbRunner = new ShareAsyncJobRunner({
    store,
    executeExtraction: completedExecutor,
    logger: () => {},
  });
  const { job: dbJob } = await store.enqueue("did:privy:alice", dbInput);
  await dbRunner.runJob(dbJob, dbInput);
  const dbDone = await store.getForOwner(dbJob.id, "did:privy:alice");
  assert.equal(dbDone?.status, "ready_for_review");
  assert.deepEqual(dbDone?.resultPayload, foregroundPayload);
  assert.equal(recoveryCalls, 0);

  // Failed foreground analysis must not burn a second allowance
  const failedId = randomUUID().toLowerCase();
  const failedUrl = "https://instagram.com/reel/FAILED_FG/";
  const failedExecutor = createShareAsyncExtractionExecutor({
    analysisUsageStore: capUsage.store,
    ownerCacheForUser: () => ({ async load() { return null; }, async save() {} }),
    publicCache: { async lookup() { return null; }, async store() {} } as never,
    search: {} as never,
    lookupSavedPlaceIds: async () => new Set<string>(),
    runRecovery: async () => {
      recoveryCalls += 1;
      throw new Error("runRecovery must not run when foreground failed");
    },
    reuseForegroundAnalysis: createForegroundShareAnalysisReuser({
      inFlight: new Map(),
      findOwnerAnalysis: async () => ({
        sessionId: randomUUID(),
        requestHash: shareAnalysisInputHash({ sourceUrl: failedUrl, caption: "" }),
        status: "failed",
        response: null,
      }),
    }),
  });
  const failedInput = normalizeShareAsyncJobCreateInput({
    source_url: failedUrl,
    idempotency_key: failedId,
    foreground_analysis_id: failedId,
  });
  const { job: failedJob } = await store.enqueue("did:privy:alice", failedInput);
  await new ShareAsyncJobRunner({ store, executeExtraction: failedExecutor, logger: () => {} }).runJob(failedJob, failedInput);
  const failedDone = await store.getForOwner(failedJob.id, "did:privy:alice");
  assert.equal(failedDone?.status, "failed");
  assert.equal(recoveryCalls, 0);

  // Reject invalid/conflicting foreground_analysis_id
  assert.throws(
    () => normalizeShareAsyncJobCreateInput({ source_url: completedUrl, foreground_analysis_id: "not-a-uuid" }),
    (err: unknown) => err instanceof ShareAsyncJobError && err.status === 400,
  );
  assert.throws(
    () => normalizeShareAsyncJobCreateInput({
      source_url: completedUrl,
      foreground_analysis_id: foregroundId,
      foregroundAnalysisId: completedId,
    }),
    (err: unknown) => err instanceof ShareAsyncJobError && err.status === 400,
  );
});
