import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { AnalysisControlError } from "./analysisUsage.js";
import {
  PublicUrlExtractionCache,
  catalogMatchSupportsQuery,
  composeLayeredExtractionCache,
  createCostOptimizedPlaceSearch,
  detectQueryCityHint,
  extractPrimaryVenueName,
  isMainlandChinaQuery,
  type LayeredExtractionCacheStats,
  type PlaceSearchWaterfallStats,
} from "./analysisCostWaterfall.js";
import type { CanonicalPlaceDetailResponse } from "./canonicalSocialPlaces.js";
import { analyzeSocialCaption, type SemanticExtractionCache, type SemanticMapPlace } from "./socialSemanticExtraction.js";

const sha256 = (value: string) => createHash("sha256").update(value).digest("hex");

function createMemoryOwnerCache(): SemanticExtractionCache {
  const store = new Map<string, unknown>();
  return {
    load: async (key) => store.get(key),
    save: async (key, raw) => {
      store.set(key, raw);
    },
  };
}

function makeCatalogDetail(overrides: {
  id?: string;
  googlePlaceId?: string | null;
  amapId?: string | null;
  name: string;
  address: string;
  city: string;
  district?: string | null;
  lat?: number;
  lng?: number;
  aliases?: string[];
}): CanonicalPlaceDetailResponse {
  return {
    schema_version: "1.0",
    source: "pack_file",
    policy: {
      zero_paid_ads: true,
      quarantine_excluded_from_public: true,
      external_copyright_mode: "facts_and_attribution_only",
      non_mainland_gcj02_strictly_null: true,
    },
    place: {
      savvy_place_id: overrides.id ?? "savvy_test_001",
      canonical_name: overrides.name,
      localized_names: { zh_hant: overrides.name, zh_hans: null, en: null },
      aliases: overrides.aliases ?? [],
      city: overrides.city,
      district: overrides.district ?? null,
      region_jurisdiction: overrides.city === "shanghai" ? "CN_MAINLAND" : "TW",
      category: "food",
      address: overrides.address,
      canonical_wgs84: { lat: overrides.lat ?? 25.0339, lng: overrides.lng ?? 121.5298 },
      display_gcj02: null,
      external_refs: {
        google_place_id: overrides.googlePlaceId === undefined ? "ChIJ_test_place" : overrides.googlePlaceId,
        amap_id: overrides.amapId ?? null,
        apple_muid: null,
        overture_id: null,
        osm_id: null,
      },
      verified_at: "2026-12-12T00:00:00Z",
      social_links: [],
      social_link_count: 0,
    },
  } as unknown as CanonicalPlaceDetailResponse;
}

test("L0 PublicUrlExtractionCache: shares viral public URL across users while isolating private/non-URL text", async () => {
  let clock = 1_700_000_000_000;
  const publicCache = new PublicUrlExtractionCache({
    ttlMs: 30 * 24 * 60 * 60 * 1000,
    now: () => clock,
  });

  const ownerA = createMemoryOwnerCache();
  const ownerB = createMemoryOwnerCache();
  const statsA: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  const statsB: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };

  const viralUrlUserA = "https://www.instagram.com/reel/SAVVY123/?igsh=userA&utm_source=ig_share";
  const viralUrlUserB = "https://instagram.com/reel/SAVVY123?utm_medium=copy_link";

  let extractCalls = 0;
  const rawExtraction = {
    venues: [
      {
        name: { value: "鼎泰豐", quote: "鼎泰豐", source: "caption" },
        branch: { value: "信義本店", quote: "信義本店", source: "caption" },
        address: { value: "信義路二段194號", quote: "信義路二段194號", source: "caption" },
        transport: null,
      },
    ],
    nonPlaceMentions: [],
  };
  const fakeSearch = async (): Promise<SemanticMapPlace[]> => [
    { id: "ChIJ_dtf", name: "鼎泰豐 信義本店", address: "台北市大安區信義路二段194號", latitude: 25.0339, longitude: 121.5298 },
  ];

  // User A pays 1 extraction call
  const resA = await analyzeSocialCaption(
    { caption: "台北必吃 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: composeLayeredExtractionCache({ ownerCache: ownerA, publicCache, sourceUrl: viralUrlUserA, stats: statsA }),
      extract: async () => {
        extractCalls += 1;
        return rawExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(resA.status, "ready");
  assert.equal(extractCalls, 1);
  assert.equal(statsA.misses, 1);
  assert.equal(statsA.saves, 1);

  // User B shares same public reel with different tracking params -> L0 HIT (0 Gemini calls!)
  const resB = await analyzeSocialCaption(
    { caption: "台北必吃 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: composeLayeredExtractionCache({ ownerCache: ownerB, publicCache, sourceUrl: viralUrlUserB, stats: statsB }),
      extract: async () => {
        extractCalls += 1;
        return rawExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(resB.status, "ready");
  assert.equal(extractCalls, 1, "User B must hit L0 shared cache with 0 extra LLM extraction");
  assert.equal(statsB.l0PublicHits, 1);

  // Privacy counterexample 1: Different private note on same URL -> different inputKey -> MISS (zero leak)
  const ownerC = createMemoryOwnerCache();
  const statsC: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  await analyzeSocialCaption(
    { caption: "My private anniversary dinner note 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: composeLayeredExtractionCache({ ownerCache: ownerC, publicCache, sourceUrl: viralUrlUserB, stats: statsC }),
      extract: async () => {
        extractCalls += 1;
        return rawExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(statsC.l0PublicHits, 0);
  assert.equal(extractCalls, 2);

  // Privacy counterexample 2: Disallowed/non-public URL never reads or writes L0
  const badKey = sha256("any-key");
  for (const badUrl of [undefined, "", "https://evil.example.com/reel/1", "http://instagram.com/reel/1", "https://127.0.0.1/p/1"]) {
    await publicCache.save(badUrl, badKey, { venues: [] });
    assert.equal(await publicCache.load(badUrl, badKey), undefined);
  }

  // Expiry invariant: after 30 days TTL, L0 entry expires cleanly
  clock += 31 * 24 * 60 * 60 * 1000;
  const ownerD = createMemoryOwnerCache();
  const statsD: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  const layeredD = composeLayeredExtractionCache({ ownerCache: ownerD, publicCache, sourceUrl: viralUrlUserB, stats: statsD });
  assert.equal(await layeredD.load(sha256("expired")), undefined);
});

test("L0 PublicUrlExtractionCache degrades gracefully when DB table is not migrated yet (PG 42P01)", async () => {
  let dbCalls = 0;
  const unmigratedPool = {
    query: async () => {
      dbCalls += 1;
      const err = new Error('relation "public_url_extraction_cache" does not exist') as Error & { code: string };
      err.code = "42P01";
      throw err;
    },
  };
  const cache = new PublicUrlExtractionCache({ pool: unmigratedPool });
  const key = sha256("prompt-1");
  const url = "https://www.threads.net/@savvysave_/post/ABC123";

  assert.equal(await cache.load(url, key), undefined);
  await cache.save(url, key, { venues: [{ name: "Test" }] });
  assert.deepEqual(await cache.load(url, key), { venues: [{ name: "Test" }] });
  // Once 42P01 is observed, subsequent calls stop hammering Postgres
  assert.equal(dbCalls, 1);
});

test("L1a Catalog waterfall saves Google Places on exact match and refuses wrong-branch/wrong-number counterexamples", async () => {
  const dtfXinyi = makeCatalogDetail({
    googlePlaceId: "ChIJ_dtf_xinyi",
    name: "鼎泰豐 信義本店",
    address: "106台北市大安區信義路二段194號",
    city: "taipei",
    district: "大安區",
    aliases: ["鼎泰豐"],
  });

  // Positive invariant: matching name + branch + street number passes
  assert.equal(catalogMatchSupportsQuery("鼎泰豐 信義本店 信義路二段194號", dtfXinyi), true);

  // Counterexample 1: Different branch ("南西店") MUST NOT short-circuit to 信義本店
  assert.equal(catalogMatchSupportsQuery("鼎泰豐 南西店 台北市中山區南京西路12號", dtfXinyi), false);

  // Counterexample 2: Different street number ("105號" vs "194號") MUST NOT short-circuit
  assert.equal(catalogMatchSupportsQuery("鼎泰豐 台北市大安區信義路二段105號", dtfXinyi), false);

  // Counterexample 3 (100x Gate 2): Door-number substring trap ("10號" MUST NOT match "105號" or "210號")
  const acheng = makeCatalogDetail({
    googlePlaceId: "ChIJ_acheng",
    name: "阿城鵝肉",
    address: "104台北市中山區吉林路105號",
    city: "taipei",
    district: "中山區",
  });
  for (const [q, expected] of [
    ["阿城鵝肉 吉林路105號", true],
    ["阿城鵝肉 吉林路10號", false],
    ["阿城鵝肉 吉林路5號", false],
    ["阿城鵝肉 吉林路1號", false],
    ["阿城鵝肉 吉林路1050號", false],
    ["阿城鵝肉 台中市西屯區", false], // city mismatch guard
  ] as const) {
    assert.equal(catalogMatchSupportsQuery(q, acheng), expected, `catalogMatchSupportsQuery failed for: ${q}`);
  }

  // Counterexample 4 (100x Gate 2): Multi-word Latin venue names stay intact when stripping address suffix
  assert.equal(extractPrimaryVenueName("Din Tai Fung 台北市大安區信義路二段194號"), "Din Tai Fung");
  assert.equal(extractPrimaryVenueName("Lai Lai Xiaolongbao No. 506 Tianjin Rd"), "Lai Lai Xiaolongbao");

  const stats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0,
    l1ChinaAmapHits: 0,
    l1BurstCacheHits: 0,
    l1InFlightCoalesced: 0,
    l3GooglePlacesCalls: 0,
  };
  const search = createCostOptimizedPlaceSearch({
    canonicalStore: {
      matchPlace: async () => dtfXinyi,
    },
    googleSearch: async (q) => [
      { id: "ChIJ_google_nanxi", name: q, address: "台北市中山區南京西路12號", latitude: 25.052, longitude: 121.52 },
    ],
    stats,
  });

  // 1) Exact catalog hit -> $0 (0 Google Places calls)
  const hit = await search("鼎泰豐 信義本店 信義路二段194號");
  assert.equal(hit[0]?.id, "ChIJ_dtf_xinyi");
  assert.equal(stats.l1CatalogHits, 1);
  assert.equal(stats.l3GooglePlacesCalls, 0);

  // 2) Wrong branch counterexample -> falls through safely to L3 Google Places!
  const nanxi = await search("鼎泰豐 南西店 台北市中山區南京西路12號");
  assert.equal(nanxi[0]?.id, "ChIJ_google_nanxi");
  assert.equal(stats.l3GooglePlacesCalls, 1);

  // 3) Burst repeat of the exact same query within 15 min -> L1c burst hit (0 extra Google Places calls!)
  const nanxiRepeat = await search("鼎泰豐 南西店 台北市中山區南京西路12號");
  assert.equal(nanxiRepeat[0]?.id, "ChIJ_google_nanxi");
  assert.equal(stats.l1BurstCacheHits, 1);
  assert.equal(stats.l3GooglePlacesCalls, 1);
});

test("L1b Mainland China Amap router: strict CN vs TW/HK/JP boundary table", async () => {
  const cases: Array<[string, boolean]> = [
    ["上海 萊萊小籠 黃浦區天津路506號", true],
    ["Shanghai Wukang Road Coffee", true],
    ["北京 國貿 四季民福烤鴨", true],
    ["成都 春熙路 火鍋", true],
    ["台北 行天宮 阿城鵝肉", false],
    ["Taipei Din Tai Fung Xinyi", false],
    ["香港 中環 蘭芳園", false],
    ["Tokyo Shinjuku Ramen", false],
    ["Seoul Hongdae BBQ", false],
    ["Manhattan Chinatown Dim Sum", false],
    ["Flushing Chinatown NYC", false],
    ["上海 台灣牛肉麵", false],
  ];
  for (const [query, expected] of cases) {
    assert.equal(isMainlandChinaQuery(query), expected, `Query routing mismatch for: ${query}`);
  }
  assert.equal(detectQueryCityHint("台北 行天宮 阿城鵝肉"), "taipei");
  assert.equal(detectQueryCityHint("Shanghai Wukang Road"), "shanghai");

  const stats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0,
    l1ChinaAmapHits: 0,
    l1BurstCacheHits: 0,
    l1InFlightCoalesced: 0,
    l3GooglePlacesCalls: 0,
  };
  const search = createCostOptimizedPlaceSearch({
    chinaResolver: async () => [
      {
        provider: "amap",
        id: "B0FF_SH_001",
        name: "莱莱小笼(天津路店)",
        address: "上海市黄浦区天津路506号",
        pname: "上海市",
        cityname: "上海市",
        latitude: 31.236,
        longitude: 121.477,
        rating: null,
        reviewCount: null,
        priceLevel: null,
        types: ["餐饮服务"],
        coordinateSystem: "WGS84",
        mapURL: "https://uri.amap.com/marker?position=121.48,31.23",
        photoUrls: [],
      },
    ],
    googleSearch: async () => {
      throw new Error("Should not call Google Places when Amap resolved Mainland China query");
    },
    stats,
  });

  const shanghaiResult = await search("上海 萊萊小籠 天津路506號");
  assert.equal(shanghaiResult[0]?.id, "B0FF_SH_001");
  assert.equal(stats.l1ChinaAmapHits, 1);
  assert.equal(stats.l3GooglePlacesCalls, 0);
});

test("100x invariants: AnalysisControlError never falls through to Google Places, and 20 concurrent callers coalesce to 1 L3 call", async () => {
  // 1) AnalysisControlError propagation invariant
  let googleCalledOnBudgetError = 0;
  const budgetGuarded = createCostOptimizedPlaceSearch({
    chinaResolver: async () => {
      throw new AnalysisControlError(429, "analysis_budget_exceeded", "Daily budget reached");
    },
    googleSearch: async () => {
      googleCalledOnBudgetError += 1;
      return [];
    },
  });
  await assert.rejects(() => budgetGuarded("上海 萊萊小籠"), AnalysisControlError);
  assert.equal(googleCalledOnBudgetError, 0, "Budget error must abort, never fall through to $0.032 Google Places");

  // 2) Concurrent stampede coalescing + caller mutation isolation
  const stats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0,
    l1ChinaAmapHits: 0,
    l1BurstCacheHits: 0,
    l1InFlightCoalesced: 0,
    l3GooglePlacesCalls: 0,
  };
  const coalescedSearch = createCostOptimizedPlaceSearch({
    googleSearch: async (q) => {
      await new Promise((r) => setTimeout(r, 25));
      return [{ id: "ChIJ_burst_1", name: q, address: "100 Road", latitude: 25.03, longitude: 121.52 }];
    },
    stats,
  });

  const allResults = await Promise.all(
    Array.from({ length: 20 }, () => coalescedSearch("Viral Stampede Noodle Shop")),
  );
  assert.equal(stats.l3GooglePlacesCalls, 1);
  assert.equal(stats.l1InFlightCoalesced, 19);
  // Mutating one caller's result must not corrupt another caller's array
  allResults[0][0].name = "MUTATED";
  assert.equal(allResults[1][0].name, "Viral Stampede Noodle Shop");
});
