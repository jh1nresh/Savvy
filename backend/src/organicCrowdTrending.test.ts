import assert from "node:assert/strict";
import test from "node:test";
import {
  HARD_MIN_K_ANONYMITY_SAVERS,
  ORGANIC_PACK_VERSION,
  PgOrganicCrowdTrendingStore,
  aggregateOrganicCrowdSignals,
  mergeOrganicTrendingIntoCanonicalList,
  projectOrganicRowToCanonicalPlace,
  type RawOrganicPlaceSignalRow,
} from "./organicCrowdTrending.js";

test("aggregateOrganicCrowdSignals enforces hard k-anonymity (k>=3) and deduplicates spam saves per user", () => {
  const now = new Date("2026-12-19T12:00:00Z");
  const recent = new Date(now.getTime() - 2 * 86_400_000);
  const older = new Date(now.getTime() - 10 * 86_400_000);
  const expired = new Date(now.getTime() - 20 * 86_400_000);

  const rows: RawOrganicPlaceSignalRow[] = [
    // Spam attempt: single user saves same venue 5 times -> still 1 distinct saver -> MUST be dropped!
    ...Array.from({ length: 5 }, () => ({
      userId: "user_spammer",
      googlePlaceId: "ChIJ_SPAM_VENUE",
      placeName: "Single User Secret Spot",
      category: "food",
      rawCity: "Kyoto",
      latitude: 35.0116,
      longitude: 135.7681,
      sourcePlatform: "instagram",
      savedAt: recent,
    })),
    // Only 2 distinct users -> below k=3 privacy floor -> MUST be dropped even if minSavers: 1 is passed!
    {
      userId: "u1",
      googlePlaceId: "ChIJ_TWO_USERS",
      placeName: "Two User Cafe",
      category: "cafe",
      rawCity: "Lisbon",
      latitude: 38.7223,
      longitude: -9.1393,
      sourcePlatform: "threads",
      savedAt: recent,
    },
    {
      userId: "u2",
      googlePlaceId: "ChIJ_TWO_USERS",
      placeName: "Two User Cafe",
      category: "cafe",
      rawCity: "Lisbon",
      latitude: 38.7223,
      longitude: -9.1393,
      sourcePlatform: "tiktok",
      savedAt: recent,
    },
    // 3 distinct users in Kyoto (cross-platform + 1 visited) -> qualifies!
    {
      userId: "u1",
      googlePlaceId: "ChIJ_KYOTO_VIRAL",
      placeName: "京都超紅抹茶",
      category: "cafe",
      rawCity: "京都市",
      address: "Kyoto Higashiyama",
      latitude: 35.0037,
      longitude: 135.7786,
      sourcePlatform: "instagram",
      savedAt: recent,
      firstVisitedAt: recent,
    },
    {
      userId: "u2",
      googlePlaceId: "ChIJ_KYOTO_VIRAL",
      placeName: "京都超紅抹茶",
      category: "cafe",
      rawCity: "Kyoto",
      latitude: 35.0038,
      longitude: 135.7785,
      sourcePlatform: "threads",
      savedAt: recent,
    },
    {
      userId: "u3",
      googlePlaceId: "ChIJ_KYOTO_VIRAL",
      placeName: "京都超紅抹茶",
      category: "cafe",
      rawCity: "Kyoto City",
      latitude: 35.0036,
      longitude: 135.7787,
      sourcePlatform: "youtube",
      savedAt: older,
    },
    // Expired save (>14d) must not count toward k-anonymity
    {
      userId: "u4",
      googlePlaceId: "ChIJ_TWO_USERS",
      placeName: "Two User Cafe",
      category: "cafe",
      rawCity: "Lisbon",
      latitude: 38.7223,
      longitude: -9.1393,
      sourcePlatform: "instagram",
      savedAt: expired,
    },
  ];

  // Even requesting minSavers: 1 cannot bypass HARD_MIN_K_ANONYMITY_SAVERS (3).
  const aggregated = aggregateOrganicCrowdSignals(rows, { now, minSavers: 1 });
  assert.equal(aggregated.length, 1);
  assert.equal(aggregated[0].venueKey, "gp_ChIJ_KYOTO_VIRAL");
  assert.equal(aggregated[0].citySlug, "kyoto");
  assert.equal(aggregated[0].distinctSavers14d, 3);
  assert.equal(aggregated[0].distinctVisitors14d, 1);
  assert.deepEqual(aggregated[0].platformBreakdown, { instagram: 1, threads: 1, youtube: 1 });
  // Ensure zero PII leaked into serialized output
  const serialized = JSON.stringify(aggregated);
  assert.ok(!serialized.includes("user_spammer") && !serialized.includes("u1"));
});

test("mergeOrganicTrendingIntoCanonicalList boosts matching venues without duplicating and appends new global spots", () => {
  const now = new Date("2026-12-19T12:00:00Z");
  const existingRow = aggregateOrganicCrowdSignals(
    ["u1", "u2", "u3"].map((u) => ({
      userId: u,
      savvyPlaceId: "svp_taipei_ramen_01",
      googlePlaceId: "ChIJ_EXISTING",
      placeName: "醇一拉麵",
      category: "food",
      rawCity: "台北",
      latitude: 25.033,
      longitude: 121.543,
      sourcePlatform: "threads",
      savedAt: now,
    })),
    { now },
  )[0];
  const brandNewRow = aggregateOrganicCrowdSignals(
    ["u1", "u2", "u3", "u4"].map((u) => ({
      userId: u,
      googlePlaceId: "ChIJ_LISBON_PASTRY",
      placeName: "Manteigaria Lisbon",
      category: "dessert",
      rawCity: "Lisbon",
      latitude: 38.7107,
      longitude: -9.1436,
      sourcePlatform: "instagram",
      savedAt: now,
    })),
    { now },
  )[0];

  const existingCanonical = projectOrganicRowToCanonicalPlace(existingRow);
  existingCanonical.unbiased_consensus.source_count = 5;
  existingCanonical.unbiased_consensus.creator_count = 4;
  existingCanonical.pack_version = "v20261211-cn18-monid";

  const merged = mergeOrganicTrendingIntoCanonicalList({
    places: [existingCanonical],
    organicRows: [existingRow, brandNewRow],
    limit: 50,
  });

  assert.equal(merged.boostedCount, 1);
  assert.equal(merged.addedCount, 1);
  assert.equal(merged.places.length, 2);
  // Existing venue boosted additively without duplicating
  assert.equal(merged.places[0].unbiased_consensus.source_count, 8);
  assert.equal(merged.places[0].unbiased_consensus.creator_count, 7);
  // Brand-new global venue projected cleanly with zero social links / zero PII
  assert.equal(merged.places[1].canonical_name, "Manteigaria Lisbon");
  assert.equal(merged.places[1].city, "lisbon");
  assert.equal(merged.places[1].pack_version, ORGANIC_PACK_VERSION);
  assert.deepEqual(merged.places[1].social_links, []);
});

test("aggregateOrganicCrowdSignals fuzz invariant: emitted venues ALWAYS satisfy k>=3, valid coords, and zero PII across 100 trials", () => {
  let seed = 0x1337c0de;
  const rand = () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 0x100000000;
  };
  const now = new Date("2026-12-19T12:00:00Z");

  for (let trial = 0; trial < 100; trial += 1) {
    const rows: RawOrganicPlaceSignalRow[] = [];
    const n = Math.floor(rand() * 35);
    for (let i = 0; i < n; i += 1) {
      const venueIdx = Math.floor(rand() * 5);
      const userIdx = Math.floor(rand() * 6);
      rows.push({
        userId: `usr_secret_${userIdx}`,
        googlePlaceId: `ChIJ_V${venueIdx}`,
        placeName: `Spot ${venueIdx}`,
        category: "food",
        rawCity: venueIdx % 2 === 0 ? "Taipei" : "Kyoto",
        latitude: rand() < 0.1 ? 0 : 25 + rand(),
        longitude: rand() < 0.1 ? 0 : 121 + rand(),
        sourcePlatform: rand() < 0.5 ? "instagram" : "threads",
        savedAt: new Date(now.getTime() - rand() * 20 * 86_400_000),
      });
    }
    const out = aggregateOrganicCrowdSignals(rows, { now, minSavers: 1 });
    for (const item of out) {
      assert.ok(item.distinctSavers14d >= HARD_MIN_K_ANONYMITY_SAVERS);
      assert.ok(item.decayedSaveScore > 0);
      assert.ok(item.wgs84Lat >= -90 && item.wgs84Lat <= 90);
      assert.ok(item.wgs84Lng >= -180 && item.wgs84Lng <= 180);
      assert.ok(!JSON.stringify(item).includes("usr_secret_"));
    }
  }
});

test("PgOrganicCrowdTrendingStore degrades cleanly on missing table (42P01)", async () => {
  const missingErr = Object.assign(new Error("relation does not exist"), { code: "42P01" });
  const missingPool = {
    query: async () => {
      throw missingErr;
    },
    connect: async () => {
      throw missingErr;
    },
  };
  const store = new PgOrganicCrowdTrendingStore(missingPool as never);
  assert.deepEqual(await store.listTrendingForQuery({ city: "kyoto" }), []);
  assert.equal((await store.getReadyCountsByCity()).size, 0);
  const res = await store.refreshSnapshot(new Date(), { allowMissingTable: true });
  assert.equal(res.tableMissing, true);
  assert.equal(res.upserted, 0);
});

test("mergeOrganicTrendingIntoCanonicalList reserves tail slots for new organic venues even when canonical page is full", () => {
  const now = new Date("2026-12-19T12:00:00Z");
  const fullCanonicalPage = Array.from({ length: 10 }, (_, idx) => {
    const row = aggregateOrganicCrowdSignals(
      ["u1", "u2", "u3"].map((u) => ({
        userId: u,
        savvyPlaceId: `svp_seed_place_${idx}`,
        googlePlaceId: `ChIJ_SEED_${idx}`,
        placeName: `Seed Place ${idx}`,
        category: "food",
        rawCity: "Taipei",
        latitude: 25.03 + idx * 0.001,
        longitude: 121.54,
        sourcePlatform: "threads",
        savedAt: now,
      })),
      { now },
    )[0];
    return projectOrganicRowToCanonicalPlace(row);
  });

  const newGlobalSpot = aggregateOrganicCrowdSignals(
    ["u1", "u2", "u3", "u4"].map((u) => ({
      userId: u,
      googlePlaceId: "ChIJ_NEW_KYOTO_SPOT",
      placeName: "Kyoto New Viral Bakery",
      category: "cafe",
      rawCity: "Kyoto",
      latitude: 35.0116,
      longitude: 135.7681,
      sourcePlatform: "instagram",
      savedAt: now,
    })),
    { now },
  )[0];

  const merged = mergeOrganicTrendingIntoCanonicalList({
    places: fullCanonicalPage,
    organicRows: [newGlobalSpot],
    limit: 10,
  });

  assert.equal(merged.places.length, 10, "Must respect requested page limit");
  assert.equal(merged.addedCount, 1);
  assert.ok(
    merged.places.some((p) => p.external_refs.google_place_id === "ChIJ_NEW_KYOTO_SPOT"),
    "Brand-new global organic spot must still reach the client when canonical page is full",
  );
});

test("aggregateOrganicCrowdSignals converts GCJ02 and BD09 coordinates to WGS84 before aggregation", () => {
  const now = new Date("2026-12-19T12:00:00Z");
  // Shanghai People's Square: WGS84 ~(31.2304, 121.4737), GCJ02 ~(31.2284, 121.4782)
  const gcjRows: RawOrganicPlaceSignalRow[] = ["u1", "u2", "u3"].map((userId) => ({
    userId,
    amapId: "B00155L32A",
    placeName: "上海必吃本幫菜",
    category: "food",
    rawCity: "上海",
    latitude: 31.2284,
    longitude: 121.4782,
    coordinateSystem: "GCJ02",
    sourcePlatform: "xiaohongshu",
    savedAt: now,
  }));
  const aggregated = aggregateOrganicCrowdSignals(gcjRows, { now });
  assert.equal(aggregated.length, 1);
  // Converted WGS84 must differ noticeably from raw GCJ02 input (~0.0045 deg longitude shift)
  assert.ok(Math.abs(aggregated[0].wgs84Lng - 121.4782) > 0.002);
  assert.ok(Math.abs(aggregated[0].wgs84Lng - 121.4737) < 0.001);
});
