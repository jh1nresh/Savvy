import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  formatShareAsyncJobAccepted,
  formatShareAsyncJobDetail,
  normalizeShareAsyncJobCreateInput,
  SHARE_ASYNC_JOB_STATUSES,
  ShareAsyncJobError,
  ShareAsyncJobRunner,
  ShareAsyncJobStore,
  shareAsyncJobRequestHash,
} from "./shareAsyncJobs.js";
import type { ApnsSendRequest, DevicePushTokenRecord } from "./apnsNotifier.js";

type StoredJobRow = {
  id: string;
  user_id: string;
  source_url: string;
  caption: string | null;
  idempotency_key: string | null;
  request_hash: string;
  status: string;
  result_payload: Record<string, unknown> | null;
  place_count: number;
  error_code: string | null;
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
        const [userId, sourceUrl, caption, idempotencyKey, requestHash] = values as [
          string,
          string,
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
          source_url: sourceUrl,
          caption,
          idempotency_key: idempotencyKey,
          request_hash: requestHash,
          status: "queued",
          result_payload: null,
          place_count: 0,
          error_code: null,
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
        const [userId, sourceUrl, caption, requestHash] = values as [
          string,
          string,
          string | null,
          string,
        ];
        const now = new Date();
        const row: StoredJobRow = {
          id: randomUUID(),
          user_id: userId,
          source_url: sourceUrl,
          caption,
          idempotency_key: null,
          request_hash: requestHash,
          status: "queued",
          result_payload: null,
          place_count: 0,
          error_code: null,
          created_at: now,
          updated_at: now,
        };
        jobs.set(row.id, row);
        return { rows: [{ ...row }], rowCount: 1 };
      }

      if (sql.includes("/* share-async-jobs:mark-processing */")) {
        const [jobId] = values as [string];
        const row = jobs.get(jobId);
        if (!row || row.status !== "queued") return { rows: [], rowCount: 0 };
        row.status = "processing";
        row.updated_at = new Date();
        return { rows: [{ id: row.id }], rowCount: 1 };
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

  const asyncJobsSource = readFileSync(new URL("../src/shareAsyncJobs.ts", import.meta.url), "utf8");
  assert.match(
    asyncJobsSource,
    /provenance:\s*context\?\.provenance\s*\?\?\s*\{\s*kind:\s*"owner_private"\s*\}/,
    "async extraction must preserve fail-closed L0 cache provenance",
  );

  const migration = readFileSync(
    new URL("../../supabase/migrations/20260820010000_share_async_jobs_and_push_tokens.sql", import.meta.url),
    "utf8",
  );
  assert.match(migration, /create table if not exists public\.share_extension_async_jobs/i);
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
