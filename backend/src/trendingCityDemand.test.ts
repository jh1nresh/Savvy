import assert from "node:assert/strict";
import test from "node:test";
import {
  CityDemandCollector,
  DEFAULT_MONTHLY_TRENDING_BUDGET_USD,
  HARD_MAX_MONTHLY_TRENDING_BUDGET_USD,
  LAYER1_SATURATION_THRESHOLD,
  PgTrendingCityDemandStore,
  normalizeCityIdentity,
  selectCitiesForAutoRefresh,
  type CityDemandRecord,
} from "./trendingCityDemand.js";

test("normalizeCityIdentity maps localized Asian & global cities and rejects hostile inputs", () => {
  assert.deepEqual(normalizeCityIdentity("台北市"), { slug: "taipei", jurisdiction: "TW" });
  assert.deepEqual(normalizeCityIdentity("Taipei City"), { slug: "taipei", jurisdiction: "TW" });
  assert.deepEqual(normalizeCityIdentity("京都"), { slug: "kyoto", jurisdiction: "GLOBAL" });
  assert.deepEqual(normalizeCityIdentity("東京"), { slug: "tokyo", jurisdiction: "GLOBAL" });
  assert.deepEqual(normalizeCityIdentity("上海市"), { slug: "shanghai", jurisdiction: "CN_MAINLAND" });
  assert.deepEqual(normalizeCityIdentity("Chiang Mai"), { slug: "chiang_mai", jurisdiction: "GLOBAL" });
  assert.deepEqual(normalizeCityIdentity("Lisbon"), { slug: "lisbon", jurisdiction: "GLOBAL" });
  assert.deepEqual(normalizeCityIdentity("New York City"), { slug: "new_york", jurisdiction: "GLOBAL" });
  // Hostile / garbage inputs rejected
  assert.equal(normalizeCityIdentity(""), null);
  assert.equal(normalizeCityIdentity("   "), null);
  assert.equal(normalizeCityIdentity("x"), null);
  assert.equal(normalizeCityIdentity("a".repeat(85)), null);
  assert.equal(normalizeCityIdentity("🚀🔥"), null);
  assert.equal(normalizeCityIdentity("'; drop table places;--"), null);
});

test("selectCitiesForAutoRefresh enforces monthly budget ceiling strictly", () => {
  const now = new Date("2026-12-19T02:15:00Z");

  // Already spent $14.80 of $15.00 monthly cap -> remaining $0.20 < $0.35 per city -> 0 cities selected.
  const exhausted = selectCitiesForAutoRefresh({
    demandRows: [
      {
        citySlug: "kyoto",
        jurisdiction: "GLOBAL",
        viewportHits7d: 40,
        organicSaves7d: 12,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      },
    ],
    monthSpentUsd: 14.8,
    monthlyBudgetUsd: DEFAULT_MONTHLY_TRENDING_BUDGET_USD,
    perCityBudgetUsd: 0.35,
    runBudgetUsd: 2.5,
    now,
  });
  assert.equal(exhausted.budgetExhausted, true);
  assert.equal(exhausted.selected.length, 0);
  assert.equal(exhausted.plannedRunSpendUsd, 0);

  // Remaining $0.75 of $15.00 -> caps run to exactly 2 cities ($0.70 <= $0.75).
  const partial = selectCitiesForAutoRefresh({
    demandRows: [
      {
        citySlug: "kyoto",
        jurisdiction: "GLOBAL",
        viewportHits7d: 50,
        organicSaves7d: 10,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      },
      {
        citySlug: "bangkok",
        jurisdiction: "GLOBAL",
        viewportHits7d: 30,
        organicSaves7d: 8,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      },
      {
        citySlug: "london",
        jurisdiction: "GLOBAL",
        viewportHits7d: 20,
        organicSaves7d: 5,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      },
    ],
    seedCities: [],
    monthSpentUsd: 14.25,
    monthlyBudgetUsd: 15.0,
    perCityBudgetUsd: 0.35,
    runBudgetUsd: 2.5,
    now,
  });
  assert.equal(partial.budgetExhausted, false);
  assert.deepEqual(
    partial.selected.map((c) => c.citySlug),
    ["kyoto", "bangkok"],
  );
  assert.equal(partial.plannedRunSpendUsd, 0.7);
  assert.ok(partial.skipped.some((s) => s.citySlug === "london" && s.reason === "budget_cap"));
});

test("selectCitiesForAutoRefresh ranks unlocked active demand above cold seeds, blocks noise/fresh/failing/Layer1-saturated cities", () => {
  const now = new Date("2026-12-19T02:15:00Z");
  const twoDaysAgo = new Date(now.getTime() - 2 * 86_400_000);
  const tenDaysAgo = new Date(now.getTime() - 10 * 86_400_000);
  const twentyDaysAgo = new Date(now.getTime() - 20 * 86_400_000);

  const plan = selectCitiesForAutoRefresh({
    demandRows: [
      // Unlocked non-seed travel city with real saves & views -> must beat cold seeds
      {
        citySlug: "kyoto",
        jurisdiction: "GLOBAL",
        viewportHits7d: 18,
        organicSaves7d: 6,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      },
      // Random map-pan noise (only 2 views, 0 saves) -> blocked below threshold
      {
        citySlug: "reykjavik",
        jurisdiction: "GLOBAL",
        viewportHits7d: 2,
        organicSaves7d: 0,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      },
      // Recently refreshed 2 days ago -> skipped within 7d cadence
      {
        citySlug: "tokyo",
        jurisdiction: "GLOBAL",
        viewportHits7d: 100,
        organicSaves7d: 30,
        lastRefreshedAt: twoDaysAgo,
        consecutiveFailures: 0,
      },
      // 3 consecutive failures with lastFailedAt 2 days ago -> in 14d failure backoff
      {
        citySlug: "paris",
        jurisdiction: "GLOBAL",
        viewportHits7d: 50,
        organicSaves7d: 15,
        lastRefreshedAt: twentyDaysAgo,
        lastFailedAt: twoDaysAgo,
        consecutiveFailures: 3,
        updatedAt: twoDaysAgo,
      },
      // 3 consecutive failures with lastFailedAt 20 days ago, even though updatedAt was 1 minute ago
      // from ongoing user demand -> cooldown MUST have expired so active cities recover.
      {
        citySlug: "london",
        jurisdiction: "GLOBAL",
        viewportHits7d: 10,
        organicSaves7d: 3,
        lastRefreshedAt: twentyDaysAgo,
        lastFailedAt: twentyDaysAgo,
        consecutiveFailures: 3,
        updatedAt: new Date(now.getTime() - 60_000),
      },
      // Already saturated by Layer 1 organic crowd trending -> skip paid Monid scraping
      {
        citySlug: "taipei",
        jurisdiction: "TW",
        viewportHits7d: 200,
        organicSaves7d: 50,
        lastRefreshedAt: tenDaysAgo,
        consecutiveFailures: 0,
        organicTrendingReadyCount: LAYER1_SATURATION_THRESHOLD,
      },
    ],
    seedCities: ["taipei", "tokyo", "seoul"],
    monthSpentUsd: 0,
    monthlyBudgetUsd: 15,
    runBudgetUsd: 1.05, // 3 slots max
    perCityBudgetUsd: 0.35,
    now,
  });

  assert.deepEqual(
    plan.selected.map((c) => c.citySlug),
    ["kyoto", "london", "seoul"],
  );
  assert.equal(plan.selected[0].source, "active_demand");
  assert.equal(plan.selected[1].source, "active_demand");
  assert.equal(plan.selected[2].source, "cold_start_seed");

  const skipBySlug = new Map(plan.skipped.map((s) => [s.citySlug, s.reason]));
  assert.equal(skipBySlug.get("reykjavik"), "below_demand_threshold");
  assert.equal(skipBySlug.get("tokyo"), "fresh_within_cadence");
  assert.equal(skipBySlug.get("paris"), "failure_backoff");
  assert.equal(skipBySlug.get("taipei"), "layer1_saturated");
});

test("selectCitiesForAutoRefresh fuzz invariant: planned spend NEVER exceeds monthly or run cap across 200 seeded trials", () => {
  let state = 0x5eed1234;
  const nextRand = () => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return state / 0x100000000;
  };
  const now = new Date("2026-12-19T02:15:00Z");

  for (let trial = 0; trial < 200; trial += 1) {
    const monthlyCap = Math.min(HARD_MAX_MONTHLY_TRENDING_BUDGET_USD, 1 + nextRand() * 60);
    const monthSpent = nextRand() * (monthlyCap + 5);
    const runCap = 0.2 + nextRand() * 6;
    const perCity = 0.1 + nextRand() * 1.5;
    const count = Math.floor(nextRand() * 20);
    const rows: CityDemandRecord[] = [];
    for (let i = 0; i < count; i += 1) {
      rows.push({
        citySlug: `city_${i}`,
        jurisdiction: "GLOBAL",
        viewportHits7d: Math.floor(nextRand() * 50),
        organicSaves7d: Math.floor(nextRand() * 20),
        lastRefreshedAt: nextRand() < 0.5 ? null : new Date(now.getTime() - nextRand() * 30 * 86_400_000),
        consecutiveFailures: Math.floor(nextRand() * 5),
        updatedAt: new Date(now.getTime() - nextRand() * 20 * 86_400_000),
      });
    }

    const plan = selectCitiesForAutoRefresh({
      demandRows: rows,
      monthSpentUsd: monthSpent,
      monthlyBudgetUsd: monthlyCap,
      runBudgetUsd: runCap,
      perCityBudgetUsd: perCity,
      now,
    });

    assert.ok(
      plan.plannedRunSpendUsd <= plan.effectiveRunBudgetUsd + 1e-4,
      `trial ${trial}: planned ${plan.plannedRunSpendUsd} exceeded effective cap ${plan.effectiveRunBudgetUsd}`,
    );
    if (plan.monthSpentUsd + 1e-4 >= plan.monthlyBudgetUsd) {
      assert.equal(plan.plannedRunSpendUsd, 0, `trial ${trial}: already-exhausted month must plan $0`);
      assert.equal(plan.budgetExhausted, true);
    } else {
      assert.ok(
        plan.monthSpentUsd + plan.plannedRunSpendUsd <= plan.monthlyBudgetUsd + 1e-4,
        `trial ${trial}: monthly total exceeded cap`,
      );
    }
    assert.equal(new Set(plan.selected.map((s) => s.citySlug)).size, plan.selected.length);
  }
});

test("CityDemandCollector batches hits in bounded memory and degrades silently on missing table (42P01)", async () => {
  const calls: { sql: string; params: unknown[] }[] = [];
  const collector = new CityDemandCollector(
    async (sql, params) => {
      calls.push({ sql, params });
    },
    { maxBufferedCities: 3, flushThreshold: 10 },
  );

  collector.recordViewportHit("台北市");
  collector.recordViewportHit("Taipei City");
  collector.recordOrganicSave("京都");
  collector.recordViewportHit("Bangkok");
  collector.recordViewportHit("Paris"); // Dropped past maxBufferedCities=3
  collector.recordViewportHit("invalid🚀"); // Ignored

  assert.equal(collector.bufferedCityCount, 3);
  await collector.flush();
  assert.equal(calls.length, 1);
  assert.deepEqual(calls[0].params[0], ["taipei", "kyoto", "bangkok"]);
  assert.deepEqual(calls[0].params[2], [2, 0, 1]);
  assert.deepEqual(calls[0].params[3], [0, 1, 0]);
  assert.equal(collector.bufferedCityCount, 0);

  // Missing-table 42P01 disables collector silently without throwing.
  let missingAttempts = 0;
  const missingCollector = new CityDemandCollector(async () => {
    missingAttempts += 1;
    const err = new Error("relation does not exist") as Error & { code: string };
    err.code = "42P01";
    throw err;
  });
  missingCollector.recordViewportHit("tokyo");
  await missingCollector.flush();
  missingCollector.recordViewportHit("osaka");
  await missingCollector.flush();
  assert.equal(missingAttempts, 1, "42P01 must disable further DB flushes cleanly");
});

test("PgTrendingCityDemandStore fails closed on missing ledger in live mode and reserves budget atomically", async () => {
  const missingTableErr = Object.assign(new Error("relation does not exist"), { code: "42P01" });
  const missingPool = {
    query: async () => {
      throw missingTableErr;
    },
    connect: async () => ({
      query: async (sql: string) => {
        if (sql === "begin" || sql === "rollback" || sql.includes("pg_advisory_xact_lock")) {
          return { rows: [] };
        }
        throw missingTableErr;
      },
      release: () => {},
    }),
  };
  const missingStore = new PgTrendingCityDemandStore(missingPool as never);
  // Dry-run allows missing table, live mode MUST fail closed.
  assert.equal(await missingStore.getCurrentMonthSpentUsd(new Date(), { allowMissingTable: true }), 0);
  await assert.rejects(
    () => missingStore.getCurrentMonthSpentUsd(new Date(), { allowMissingTable: false }),
    /failed closed/i,
  );
  await assert.rejects(
    () =>
      missingStore.reserveCityBudgetSlot({
        citySlug: "taipei",
        jurisdiction: "TW",
        mode: "auto",
        cityCapUsd: 0.35,
        monthlyBudgetUsd: 15,
      }),
    /failed closed/i,
  );

  // Atomic concurrent reservation rejects second overlap when monthly cap would be exceeded.
  let storedSpent = 14.65;
  let committedReservations = 0;
  let rollbacks = 0;
  const fakePool = {
    query: async () => ({ rows: [] }),
    connect: async () => ({
      query: async (sql: string, params?: unknown[]) => {
        if (sql.includes("sum(estimated_usd)")) {
          return { rows: [{ spent: storedSpent }] };
        }
        if (sql.includes("insert into trending_refresh_runs")) {
          storedSpent = Math.round((storedSpent + Number(params?.[4] ?? 0)) * 10_000) / 10_000;
          committedReservations += 1;
        }
        if (sql === "rollback") rollbacks += 1;
        return { rows: [] };
      },
      release: () => {},
    }),
  };
  const store = new PgTrendingCityDemandStore(fakePool as never);
  const first = await store.reserveCityBudgetSlot({
    citySlug: "taipei",
    jurisdiction: "TW",
    mode: "auto",
    cityCapUsd: 0.35,
    monthlyBudgetUsd: 15,
  });
  assert.equal(first.reserved, true);
  assert.ok(first.runId?.startsWith("trr_taipei_"));
  assert.equal(committedReservations, 1);

  const second = await store.reserveCityBudgetSlot({
    citySlug: "kyoto",
    jurisdiction: "GLOBAL",
    mode: "auto",
    cityCapUsd: 0.35,
    monthlyBudgetUsd: 15,
  });
  assert.equal(second.reserved, false);
  assert.equal(second.runId, null);
  assert.equal(committedReservations, 1);
  assert.equal(rollbacks, 1);
});
