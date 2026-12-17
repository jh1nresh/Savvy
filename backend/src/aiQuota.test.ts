import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  applyDailyAIQuotaHeaders,
  dailyAILimitExceededBody,
  DailyAIQuotaStore,
  DailyAIQuotaUnavailableError,
  type DailyAIQuotaQueryable,
  FREE_DAILY_AI_LIMIT,
} from "./aiQuota.js";

function createMockQuotaPool(): {
  pool: DailyAIQuotaQueryable;
  table: Map<string, number>;
} {
  const table = new Map<string, number>();
  const pool: DailyAIQuotaQueryable = {
    async query(sql, values = []) {
      const userId = String(values[0]);
      const dayKey = String(values[1]);
      const key = `${userId}|${dayKey}`;
      if (sql.includes("insert into daily_ai_quota_usage")) {
        const limit = Number(values[2]);
        const current = table.get(key) ?? 0;
        if (current >= limit) {
          return { rows: [] };
        }
        const next = current + 1;
        table.set(key, next);
        return { rows: [{ used_count: next }] };
      }
      if (sql.includes("update daily_ai_quota_usage")) {
        const current = table.get(key) ?? 0;
        const next = Math.max(0, current - 1);
        table.set(key, next);
        return { rows: [{ used_count: next }] };
      }
      throw new Error(`Unexpected SQL: ${sql}`);
    },
  };
  return { pool, table };
}

test("DailyAIQuotaStore persists usage across store recreation (restarts) via Postgres and blocks the 11th call", async () => {
  assert.equal(FREE_DAILY_AI_LIMIT, 10);
  const nowMs = Date.UTC(2026, 11, 6, 15, 30, 0);
  const { pool } = createMockQuotaPool();

  // Instance 1 consumes 7 calls before simulated Railway restart.
  const storeBeforeRestart = new DailyAIQuotaStore({ pool, freeLimit: 10, now: () => nowMs });
  for (let i = 1; i <= 7; i += 1) {
    const d = await storeBeforeRestart.consume("user-free", "free");
    assert.equal(d.allowed, true);
    if (d.allowed && d.tier === "free") {
      assert.equal(d.used, i);
      assert.equal(d.remaining, 10 - i);
    }
  }

  // Instance 2 (fresh store after restart) picks up at count 7, allows 8..10, blocks 11th.
  const storeAfterRestart = new DailyAIQuotaStore({ pool, freeLimit: 10, now: () => nowMs });
  for (let i = 8; i <= 10; i += 1) {
    const d = await storeAfterRestart.consume("user-free", "free");
    assert.equal(d.allowed, true);
    if (d.allowed && d.tier === "free") {
      assert.equal(d.used, i);
      assert.equal(d.remaining, 10 - i);
      assert.equal(d.resetAt, "2026-12-07T00:00:00.000Z");
    }
  }

  const blocked = await storeAfterRestart.consume("user-free", "free");
  assert.equal(blocked.allowed, false);
  if (!blocked.allowed) {
    assert.equal(blocked.limit, 10);
    assert.equal(blocked.used, 10);
    assert.equal(blocked.remaining, 0);
    assert.ok(blocked.retryAfterSeconds > 0);
    assert.deepEqual(dailyAILimitExceededBody(blocked), {
      code: "daily_ai_limit_reached",
      error: "Daily free Savvy AI limit reached (10/day). Upgrade to Savvy Pro for unlimited AI.",
      limit: 10,
      used: 10,
      resetAt: "2026-12-07T00:00:00.000Z",
    });
  }

  // Refunding 1 slot restores remaining=1 in DB and updates post-refund headers.
  const refunded = await storeAfterRestart.refund("user-free", blocked.dayKey, blocked.storage);
  assert.equal(refunded.allowed, true);
  if (refunded.allowed && refunded.tier === "free") {
    assert.equal(refunded.used, 9);
    assert.equal(refunded.remaining, 1);
    assert.equal(refunded.storage, "db");
    const headers: Record<string, string> = {};
    applyDailyAIQuotaHeaders({ setHeader: (k, v) => { headers[k] = String(v); } }, refunded);
    assert.equal(headers["X-Savvy-AI-Remaining"], "1");
  }
});

test("DailyAIQuotaStore fails closed (503) on transient DB errors and isolates 42P01 memory refunds from DB counts", async () => {
  const nowMs = Date.UTC(2026, 11, 6, 16, 0, 0);
  const { pool: basePool, table } = createMockQuotaPool();
  let mode: "ok" | "transient_error" | "missing_table" = "ok";
  const flakyPool: DailyAIQuotaQueryable = {
    async query(sql, values) {
      if (mode === "transient_error") throw new Error("transient connection reset");
      if (mode === "missing_table") {
        const err = new Error("relation daily_ai_quota_usage does not exist") as Error & { code?: string };
        err.code = "42P01";
        throw err;
      }
      return basePool.query(sql, values);
    },
  };
  const store = new DailyAIQuotaStore({ pool: flakyPool, freeLimit: 10, now: () => nowMs });

  // 2 persisted DB calls -> DB count = 2
  const d1 = await store.consume("user-flaky", "free");
  const d2 = await store.consume("user-flaky", "free");
  assert.equal(d1.allowed && d1.tier === "free" && d1.storage, "db");
  assert.equal(d2.allowed && d2.tier === "free" && d2.storage, "db");
  assert.equal(table.get("user-flaky|2026-12-06"), 2);

  // INV-B4: Transient DB outage MUST fail closed instead of granting a fresh 10/10 memory bucket.
  mode = "transient_error";
  await assert.rejects(
    () => store.consume("user-flaky", "free"),
    (err: unknown) => err instanceof DailyAIQuotaUnavailableError && err.status === 503 && err.code === "daily_ai_quota_unavailable",
  );
  assert.equal(store.trackedUserCount, 0);

  // Missing table (42P01) falls back cleanly to memory (storage: "memory")
  mode = "missing_table";
  const d3 = await store.consume("user-flaky", "free");
  assert.equal(d3.allowed, true);
  assert.equal(d3.tier === "free" && d3.storage, "memory");
  assert.equal(store.trackedUserCount, 1);

  // Table migration lands before refund -> refunding d3 MUST touch memory only, leaving DB count = 2 and memory = 0!
  mode = "ok";
  if (d3.allowed && d3.tier === "free") {
    const refunded = await store.refund("user-flaky", d3.dayKey, d3.storage);
    assert.equal(refunded.tier === "free" && refunded.storage, "memory");
    assert.equal(refunded.used, 0);
  }
  assert.equal(table.get("user-flaky|2026-12-06"), 2);
  assert.equal(store.trackedUserCount, 0);
});

test("DailyAIQuotaStore bypasses daily limit for Pro users, resets on UTC day rollover, and falls back gracefully on 42P01", async () => {
  let nowMs = Date.UTC(2026, 11, 6, 23, 59, 50);
  const { pool } = createMockQuotaPool();
  const store = new DailyAIQuotaStore({ pool, freeLimit: 10, now: () => nowMs });

  // Pro user gets unlimited calls without hitting the daily table
  for (let i = 0; i < 15; i += 1) {
    const proDecision = await store.consume("user-pro", "pro");
    assert.equal(proDecision.allowed, true);
    assert.equal(proDecision.tier, "pro");
    const headers: Record<string, string> = {};
    applyDailyAIQuotaHeaders({ setHeader: (k, v) => { headers[k] = String(v); } }, proDecision);
    assert.equal(headers["X-Savvy-AI-Tier"], "pro");
    assert.equal(headers["X-Savvy-AI-Limit"], "unlimited");
    assert.equal(headers["X-Savvy-AI-Remaining"], "unlimited");
  }

  // Free user exhausts day 1
  for (let i = 0; i < 10; i += 1) {
    assert.equal((await store.consume("user-rollover", "free")).allowed, true);
  }
  assert.equal((await store.consume("user-rollover", "free")).allowed, false);

  // Advance 15 seconds across UTC midnight -> resets to 10/day
  nowMs += 15_000;
  const afterMidnight = await store.consume("user-rollover", "free");
  assert.equal(afterMidnight.allowed, true);
  if (afterMidnight.allowed && afterMidnight.tier === "free") {
    assert.equal(afterMidnight.used, 1);
    assert.equal(afterMidnight.remaining, 9);
    assert.equal(afterMidnight.resetAt, "2026-12-08T00:00:00.000Z");
  }

  // Missing relation (42P01) falls back cleanly to bounded in-memory counter
  const missingRelationPool: DailyAIQuotaQueryable = {
    async query() {
      const err = new Error("relation daily_ai_quota_usage does not exist") as Error & { code?: string };
      err.code = "42P01";
      throw err;
    },
  };
  const fallbackStore = new DailyAIQuotaStore({
    pool: missingRelationPool,
    freeLimit: 2,
    maxTrackedUsers: 2,
    now: () => nowMs,
  });
  assert.equal((await fallbackStore.consume("u1", "free")).allowed, true);
  assert.equal((await fallbackStore.consume("u1", "free")).allowed, true);
  assert.equal((await fallbackStore.consume("u1", "free")).allowed, false);
  await fallbackStore.consume("u2", "free");
  await fallbackStore.consume("u3", "free");
  assert.ok(fallbackStore.trackedUserCount <= 2);
});

test("server.ts backs DailyAIQuotaStore with pool, refunds on error/non-200, and applies headers post-refund", async () => {
  const source = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  assert.match(source, /const dailyAIQuotaStore = new DailyAIQuotaStore\(\{\s*pool\s*\}\)/);

  const assistantStart = source.indexOf("async function handleAssistantQuery");
  const screenshotStart = source.indexOf("async function handleScreenshotCapture");
  assert.ok(assistantStart > 0 && screenshotStart > 0);
  const assistantHandler = source.slice(assistantStart, screenshotStart);
  const screenshotHandler = source.slice(screenshotStart, screenshotStart + 2800);

  for (const [label, handler] of [
    ["handleAssistantQuery", assistantHandler],
    ["handleScreenshotCapture", screenshotHandler],
  ] as const) {
    assert.match(handler, /currentEntitlementTier\(userId\)/, `${label} must check entitlement tier`);
    assert.match(handler, /await dailyAIQuotaStore\.consume\(userId, tier(?:, [^)]+)?\)/, `${label} must await durable daily quota`);
    assert.match(handler, /catch \(error\)[\s\S]*await dailyAIQuotaStore\.refund\(userId, dailyQuota\.dayKey, dailyQuota\.storage\)/, `${label} must refund matching storage on thrown error`);
    assert.match(handler, /const refundedQuota = await dailyAIQuotaStore\.refund\(userId, dailyQuota\.dayKey, dailyQuota\.storage\);\s*applyDailyAIQuotaHeaders\(response, refundedQuota\)/, `${label} must emit post-refund headers`);
    assert.match(handler, /dailyAILimitExceededBody\(dailyQuota\)/, `${label} must return daily_ai_limit_reached 429`);
  }
});
