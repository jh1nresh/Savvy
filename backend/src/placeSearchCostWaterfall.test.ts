import assert from "node:assert/strict";
import test from "node:test";
import { AnalysisControlError } from "./analysisUsage.js";
import {
  FileCanonicalSocialPlacesStore,
  type CanonicalPlaceDetailResponse,
} from "./canonicalSocialPlaces.js";
import { fileURLToPath } from "node:url";
import { gcj02ToWgs84, wgs84ToGcj02 } from "./publicDiscovery.js";
import { addressesAgree, analyzeSocialCaption, resolveGooglePlaceId } from "./socialSemanticExtraction.js";
import {
  buildSourceSearchCandidatePersistenceBody,
  runSourceSearchRecovery,
  semanticRecoveryCandidates,
} from "./sourceSearchWorker.js";
import {
  catalogMatchSupportsQuery,
  createCostOptimizedPlaceSearch,
  detectQueryCityHint,
  extractPrimaryVenueName,
  isMainlandChinaQuery,
  type PlaceSearchWaterfallStats,
} from "./placeSearchCostWaterfall.js";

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
  localizedNames?: { zh_hant?: string | null; zh_hans?: string | null; en?: string | null };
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
      localized_names: {
        zh_hant: overrides.localizedNames?.zh_hant ?? overrides.name,
        zh_hans: overrides.localizedNames?.zh_hans ?? null,
        en: overrides.localizedNames?.en ?? null,
      },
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

test("L1a Catalog waterfall saves Google Places on exact match and rejects branch, door-number, and city counterexamples", async () => {
  const dtfXinyi = makeCatalogDetail({
    googlePlaceId: "ChIJ_dtf_xinyi",
    name: "鼎泰豐 信義本店",
    address: "106台北市大安區信義路二段194號",
    city: "taipei",
    district: "大安區",
    aliases: ["鼎泰豐"],
  });
  assert.equal(catalogMatchSupportsQuery("鼎泰豐 信義本店 信義路二段194號", dtfXinyi), true);
  assert.equal(catalogMatchSupportsQuery("鼎泰豐 南西店 台北市中山區南京西路12號", dtfXinyi), false);
  assert.equal(catalogMatchSupportsQuery("鼎泰豐 台北市大安區信義路二段105號", dtfXinyi), false);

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
    ["阿城鵝肉 台中市西屯區", false],
  ] as const) {
    assert.equal(catalogMatchSupportsQuery(q, acheng), expected, `catalogMatchSupportsQuery failed for: ${q}`);
  }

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
    canonicalStore: { matchPlace: async () => dtfXinyi },
    googleSearch: async (q) => [
      { id: "ChIJ_google_nanxi", name: q, address: "台北市中山區南京西路12號", latitude: 25.052, longitude: 121.52 },
    ],
    stats,
  });

  const hit = await search("鼎泰豐 信義本店 信義路二段194號");
  assert.equal(hit[0]?.id, "ChIJ_dtf_xinyi");
  assert.equal(hit[0]?.provider, "catalog");
  assert.equal(hit[0]?.googlePlaceId, "ChIJ_dtf_xinyi");
  assert.equal(stats.l1CatalogHits, 1);
  assert.equal(stats.l3GooglePlacesCalls, 0);

  const nanxi = await search("鼎泰豐 南西店 台北市中山區南京西路12號");
  assert.equal(nanxi[0]?.id, "ChIJ_google_nanxi");
  assert.equal(stats.l3GooglePlacesCalls, 1);

  const nanxiRepeat = await search("鼎泰豐 南西店 台北市中山區南京西路12號");
  assert.equal(nanxiRepeat[0]?.id, "ChIJ_google_nanxi");
  assert.equal(stats.l1BurstCacheHits, 1);
  assert.equal(stats.l3GooglePlacesCalls, 1);
});

test("L1b Mainland China Amap router: strict CN vs TW/HK/JP/Chinatown boundary table", async () => {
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
  assert.equal(shanghaiResult[0]?.provider, "amap");
  assert.equal(shanghaiResult[0]?.googlePlaceId, undefined);
  assert.equal(stats.l1ChinaAmapHits, 1);
  assert.equal(stats.l3GooglePlacesCalls, 0);
});

test("Codex P1 #1: defaultChinaResolver enforces usageAuthorized and real chinaConfig keys without env leakage", async (t) => {
  const originalEnv = process.env;
  process.env = {
    ...originalEnv,
    // Legacy/wrong env names must never authorize or trigger Amap on their own.
    AMAP_INTERNATIONAL_API_KEY: "wrong-env-intl",
    AMAP_API_KEY: "wrong-env-key",
    AMAP_WEB_SERVICE_KEY: "env-dom-key",
  };
  t.after(() => {
    process.env = originalEnv;
  });

  const amapResponse = () =>
    Response.json({
      status: "1",
      pois: [
        {
          id: "B0FF_SH_REAL",
          name: "莱莱小笼(天津路店)",
          address: "黄浦区天津路506号",
          pname: "上海市",
          cityname: "上海市",
          location: "121.477,31.236",
          type: "餐饮服务;中餐厅",
        },
      ],
    });

  // Parameterized rejection cases: unauthorized or missing/blank keys must NEVER hit Amap fetcher.
  const unauthorizedCases = [
    { label: "omitted chinaConfig", chinaConfig: undefined },
    { label: "usageAuthorized=false with domestic key", chinaConfig: { usageAuthorized: false, domesticApiKey: "dom-key" } },
    { label: "usageAuthorized=false with intl key", chinaConfig: { usageAuthorized: false, internationalApiKey: "intl-key" } },
    { label: "usageAuthorized=true without keys", chinaConfig: { usageAuthorized: true } },
    { label: "usageAuthorized=true with whitespace keys", chinaConfig: { usageAuthorized: true, domesticApiKey: "   ", internationalApiKey: "" } },
  ];

  for (const tc of unauthorizedCases) {
    let fetchCalls = 0;
    const stats: PlaceSearchWaterfallStats = {
      l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
    };
    const search = createCostOptimizedPlaceSearch({
      chinaConfig: tc.chinaConfig
        ? { ...tc.chinaConfig, fetcher: async () => { fetchCalls += 1; return amapResponse(); } }
        : undefined,
      googleSearch: async (q) => [{ id: "ChIJ_fallback", provider: "google", googlePlaceId: "ChIJ_fallback", name: q, address: "上海市黄浦区天津路506号", latitude: 31.236, longitude: 121.477 }],
      stats,
    });
    const result = await search("上海 萊萊小籠 天津路506號");
    assert.equal(fetchCalls, 0, `${tc.label} must not call Amap fetcher`);
    assert.equal(stats.l1ChinaAmapHits, 0, `${tc.label} must not count Amap hit`);
    assert.equal(stats.l3GooglePlacesCalls, 1, `${tc.label} must fall back to L3 Google`);
    assert.equal(result[0]?.id, "ChIJ_fallback");
  }

  // Parameterized authorized cases: both internationalApiKey and domesticApiKey execute L1b Amap cleanly.
  const authorizedCases = [
    { label: "internationalApiKey", config: { usageAuthorized: true, internationalApiKey: "intl-real-key" }, expectedHost: "sg-restapi.opnavi.com" },
    { label: "domesticApiKey", config: { usageAuthorized: true, domesticApiKey: "dom-real-key" }, expectedHost: "restapi.amap.com" },
  ];

  for (const tc of authorizedCases) {
    const requestedUrls: string[] = [];
    const stats: PlaceSearchWaterfallStats = {
      l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
    };
    const search = createCostOptimizedPlaceSearch({
      chinaConfig: {
        ...tc.config,
        fetcher: async (url) => {
          requestedUrls.push(String(url));
          return amapResponse();
        },
      },
      googleSearch: async () => {
        throw new Error(`L3 Google must not run when ${tc.label} resolves Mainland China query`);
      },
      stats,
    });
    const result = await search("上海 萊萊小籠 天津路506號");
    assert.equal(requestedUrls.length, 1, `${tc.label} should execute Amap once`);
    assert.ok(requestedUrls[0]!.includes(tc.expectedHost), `${tc.label} should hit ${tc.expectedHost}`);
    assert.equal(result[0]?.id, "B0FF_SH_REAL");
    assert.equal(result[0]?.provider, "amap");
    assert.equal(result[0]?.googlePlaceId, undefined);
    assert.equal(stats.l1ChinaAmapHits, 1);
    assert.equal(stats.l3GooglePlacesCalls, 0);
  }
});

test("Codex P1 #2: non-Google IDs (catalog savvy_place_id/amap_id & Amap POI IDs) never leak into Google-only slots", async () => {
  // Unit table for resolveGooglePlaceId
  assert.equal(resolveGooglePlaceId({ id: "ChIJ_1", provider: "google", googlePlaceId: "ChIJ_1" }), "ChIJ_1");
  assert.equal(resolveGooglePlaceId({ id: "ChIJ_legacy" }), "ChIJ_legacy");
  assert.equal(resolveGooglePlaceId({ id: "ChIJ_cat", provider: "catalog", googlePlaceId: "ChIJ_cat" }), "ChIJ_cat");
  assert.equal(resolveGooglePlaceId({ id: "savvy_001", provider: "catalog" }), undefined);
  assert.equal(resolveGooglePlaceId({ id: "B0FF_001", provider: "catalog" }), undefined);
  assert.equal(resolveGooglePlaceId({ id: "B0FF_001", provider: "amap" }), undefined);
  assert.equal(resolveGooglePlaceId({ id: "B0FF_001", provider: "amap", googlePlaceId: "   " }), undefined);

  const scenarios = [
    {
      label: "L1a catalog with savvy_place_id only (no google_place_id)",
      caption: "📍鼎泰豐 信義本店\n📍台北市大安區信義路二段194號",
      venueName: "鼎泰豐",
      branch: "信義本店",
      address: "台北市大安區信義路二段194號",
      search: createCostOptimizedPlaceSearch({
        canonicalStore: {
          matchPlace: async () =>
            makeCatalogDetail({
              id: "savvy_dtf_001",
              googlePlaceId: null,
              amapId: null,
              name: "鼎泰豐 信義本店",
              address: "106台北市大安區信義路二段194號",
              city: "taipei",
              district: "大安區",
            }),
        },
        googleSearch: async () => { throw new Error("L3 must not run"); },
      }),
      expectGoogleId: undefined,
      expectProvider: "catalog" as const,
      expectProviderPlaceId: "savvy_dtf_001",
      expectEvidenceLine: "Catalog Place ID: savvy_dtf_001",
    },
    {
      label: "L1a catalog with amap_id fallback only (no google_place_id)",
      caption: "📍萊萊小籠\n📍上海市黃浦區天津路506號",
      venueName: "萊萊小籠",
      branch: null,
      address: "上海市黃浦區天津路506號",
      search: createCostOptimizedPlaceSearch({
        canonicalStore: {
          matchPlace: async () =>
            makeCatalogDetail({
              id: "savvy_sh_001",
              googlePlaceId: null,
              amapId: "B0FF_CAT_506",
              name: "萊萊小籠",
              address: "上海市黃浦區天津路506號",
              city: "shanghai",
              lat: 31.236,
              lng: 121.477,
            }),
        },
        googleSearch: async () => { throw new Error("L3 must not run"); },
      }),
      expectGoogleId: undefined,
      expectProvider: "catalog" as const,
      expectProviderPlaceId: "B0FF_CAT_506",
      expectEvidenceLine: "Catalog Place ID: B0FF_CAT_506",
    },
    {
      label: "L1a catalog WITH valid google_place_id",
      caption: "📍鼎泰豐 信義本店\n📍台北市大安區信義路二段194號",
      venueName: "鼎泰豐",
      branch: "信義本店",
      address: "台北市大安區信義路二段194號",
      search: createCostOptimizedPlaceSearch({
        canonicalStore: {
          matchPlace: async () =>
            makeCatalogDetail({
              id: "savvy_dtf_002",
              googlePlaceId: "ChIJ_dtf_xinyi",
              name: "鼎泰豐 信義本店",
              address: "106台北市大安區信義路二段194號",
              city: "taipei",
              district: "大安區",
            }),
        },
        googleSearch: async () => { throw new Error("L3 must not run"); },
      }),
      expectGoogleId: "ChIJ_dtf_xinyi",
      expectProvider: "catalog" as const,
      expectProviderPlaceId: undefined,
      expectEvidenceLine: "Google Place ID: ChIJ_dtf_xinyi",
    },
    {
      label: "L1b Mainland China Amap hit",
      caption: "📍萊萊小籠\n📍上海市黃浦區天津路506號",
      venueName: "萊萊小籠",
      branch: null,
      address: "上海市黃浦區天津路506號",
      search: createCostOptimizedPlaceSearch({
        chinaResolver: async () => [
          {
            provider: "amap",
            id: "B0FF_AMAP_506",
            name: "萊萊小籠",
            address: "上海市黃浦區天津路506號",
            pname: "上海市",
            cityname: "上海市",
            latitude: 31.236,
            longitude: 121.477,
            rating: null,
            reviewCount: null,
            priceLevel: null,
            types: ["餐饮服务"],
            coordinateSystem: "WGS84",
            mapURL: "https://uri.amap.com/marker?position=121.477,31.236",
            photoUrls: [],
          },
        ],
        googleSearch: async () => { throw new Error("L3 must not run"); },
      }),
      expectGoogleId: undefined,
      expectProvider: "amap" as const,
      expectProviderPlaceId: "B0FF_AMAP_506",
      expectEvidenceLine: "Amap Place ID: B0FF_AMAP_506",
    },
  ];

  for (const sc of scenarios) {
    const semantic = await analyzeSocialCaption(
      { caption: sc.caption },
      {
        extract: async () => ({
          venues: [
            {
              name: { value: sc.venueName, quote: sc.venueName, source: "caption" },
              branch: sc.branch ? { value: sc.branch, quote: sc.branch, source: "caption" } : null,
              address: { value: sc.address, quote: sc.address, source: "caption" },
              transport: null,
            },
          ],
        }),
        search: sc.search,
      },
    );
    assert.equal(semantic.status, "ready", sc.label);
    assert.equal(semantic.venues[0]?.mapStatus, "matched", sc.label);
    assert.equal(semantic.venues[0]?.matches[0]?.provider, sc.expectProvider, sc.label);

    const candidates = semanticRecoveryCandidates(semantic, "https://www.threads.com/@foodie/post/1");
    assert.equal(candidates.length, 1, sc.label);
    const candidate = candidates[0]!;
    assert.equal(typeof candidate.latitude, "number", `${sc.label}: latitude must be preserved`);
    assert.equal(typeof candidate.longitude, "number", `${sc.label}: longitude must be preserved`);
    assert.equal(candidate.confidence, 0.85, `${sc.label}: matched confidence preserved`);
    assert.equal(candidate.placeId, sc.expectGoogleId, `${sc.label}: placeId mismatch`);
    assert.equal(candidate.placeProvider, sc.expectProvider, `${sc.label}: placeProvider mismatch`);
    assert.equal(candidate.providerPlaceId, sc.expectProviderPlaceId, `${sc.label}: providerPlaceId mismatch`);
    assert.ok(candidate.evidence.includes(sc.expectEvidenceLine), `${sc.label}: missing ${sc.expectEvidenceLine}`);

    const persisted = buildSourceSearchCandidatePersistenceBody(candidate, "cap-1") as { evidence: Array<Record<string, unknown>> };
    const persistedGoogleEvidence = persisted.evidence.find((e) => "google_place_id" in e);

    if (sc.expectGoogleId) {
      assert.equal(
        candidate.quickFacts?.mapsUrl,
        `https://www.google.com/maps/place/?q=place_id:${encodeURIComponent(sc.expectGoogleId)}`,
        `${sc.label}: valid Google Maps URL expected`,
      );
      assert.equal(persistedGoogleEvidence?.google_place_id, sc.expectGoogleId, `${sc.label}: DB google_place_id expected`);
    } else {
      assert.equal(
        candidate.evidence.some((line) => line.startsWith("Google Place ID:")),
        false,
        `${sc.label}: must NEVER emit Google Place ID evidence`,
      );
      assert.equal(candidate.quickFacts?.mapsUrl, undefined, `${sc.label}: must NEVER fabricate Google place_id URL`);
      assert.equal(persistedGoogleEvidence, undefined, `${sc.label}: must NEVER persist non-Google ID as google_place_id`);
    }
  }

  // End-to-end runSourceSearchRecovery: Amap candidates must skip Google Maps Tools lookup.
  let mapsToolsCalls = 0;
  const recovery = await runSourceSearchRecovery(
    { sourceUrl: "https://www.instagram.com/p/amap-test/", rawText: "📍萊萊小籠\n📍上海市黃浦區天津路506號" },
    async () => "",
    async () => [],
    {
      includeMediaEvidence: false,
      mapsNameResolver: async () => {
        mapsToolsCalls += 1;
        return [{ input: "x", placeId: "ChIJ_wrong_google" }];
      },
      semanticAnalyzer: (source) =>
        analyzeSocialCaption(source, {
          extract: async () => ({
            venues: [
              {
                name: { value: "萊萊小籠", quote: "萊萊小籠", source: "caption" },
                branch: null,
                address: { value: "上海市黃浦區天津路506號", quote: "上海市黃浦區天津路506號", source: "caption" },
                transport: null,
              },
            ],
          }),
          search: createCostOptimizedPlaceSearch({
            chinaResolver: async () => [
              {
                provider: "amap",
                id: "B0FF_AMAP_E2E",
                name: "萊萊小籠",
                address: "上海市黃浦區天津路506號",
                pname: "上海市",
                cityname: "上海市",
                latitude: 31.236,
                longitude: 121.477,
                rating: null,
                reviewCount: null,
                priceLevel: null,
                types: ["餐饮服务"],
                coordinateSystem: "WGS84",
                mapURL: "https://uri.amap.com/marker?position=121.477,31.236",
                photoUrls: [],
              },
            ],
            googleSearch: async () => { throw new Error("L3 must not run"); },
          }),
        }),
    },
  );
  assert.equal(mapsToolsCalls, 0, "Amap candidates must not invoke Google Maps Tools");
  assert.equal(recovery.candidates[0]?.placeId, undefined);
  assert.equal(recovery.candidates[0]?.placeProvider, "amap");
  assert.equal(recovery.candidates[0]?.providerPlaceId, "B0FF_AMAP_E2E");
  assert.equal(recovery.candidates[0]?.latitude, 31.236);
});

test("100x invariants: AnalysisControlError propagates and 20 concurrent callers coalesce to 1 L3 call", async () => {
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
  assert.equal(googleCalledOnBudgetError, 0);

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
  allResults[0][0].name = "MUTATED";
  assert.equal(allResults[1][0].name, "Viral Stampede Noodle Shop");
});

test("100x & Overlord invariants: punctuation-only burst keys never collide, rejected flights clean up, degenerate coords/options are guarded", async () => {
  // 1. Punctuation/symbol-only queries normalize to "" and must NEVER collide in burstCache or inFlight.
  const punctuationStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const punctuationSearch = createCostOptimizedPlaceSearch({
    googleSearch: async (q) => {
      await new Promise((r) => setTimeout(r, 10));
      return [{ id: `id_${q}`, name: q, address: `Addr ${q}`, latitude: 25.03, longitude: 121.52 }];
    },
    stats: punctuationStats,
  });

  // Empty/whitespace returns [] with 0 L3 calls.
  assert.deepEqual(await punctuationSearch("   "), []);
  assert.equal(punctuationStats.l3GooglePlacesCalls, 0);

  // Concurrent distinct punctuation-only queries must NOT coalesce onto "".
  const [p1, p2, p3] = await Promise.all([
    punctuationSearch("!!!"),
    punctuationSearch("???"),
    punctuationSearch("😀🎉"),
  ]);
  assert.equal(p1[0]?.name, "!!!");
  assert.equal(p2[0]?.name, "???");
  assert.equal(p3[0]?.name, "😀🎉");
  assert.equal(punctuationStats.l1InFlightCoalesced, 0);
  assert.equal(punctuationStats.l1BurstCacheHits, 0);
  assert.equal(punctuationStats.l3GooglePlacesCalls, 3);

  // Sequential punctuation-only query must NOT hit a "" burstCache entry from an earlier symbol query.
  const p4 = await punctuationSearch("---");
  assert.equal(p4[0]?.name, "---");
  assert.equal(punctuationStats.l1BurstCacheHits, 0);
  assert.equal(punctuationStats.l3GooglePlacesCalls, 4);

  // 2. Concurrent stampede rejection must reject all waiters AND clean up inFlight so subsequent callers recover.
  let attempt = 0;
  const flakyStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const flakySearch = createCostOptimizedPlaceSearch({
    googleSearch: async (q) => {
      attempt += 1;
      await new Promise((r) => setTimeout(r, 15));
      if (attempt === 1) throw new Error("Transient L3 upstream 503");
      return [{ id: "ChIJ_recovered", name: q, address: "1 Recovery Rd", latitude: 25.03, longitude: 121.52 }];
    },
    stats: flakyStats,
  });
  const failedBurst = await Promise.allSettled(
    Array.from({ length: 10 }, () => flakySearch("Flaky Recovery Ramen")),
  );
  assert.equal(failedBurst.filter((r) => r.status === "rejected").length, 10);
  assert.equal(flakyStats.l3GooglePlacesCalls, 1);
  assert.equal(flakyStats.l1InFlightCoalesced, 9);

  // Next caller must NOT get the stale rejected promise; it triggers a clean retry and caches the recovery.
  const recovered = await flakySearch("Flaky Recovery Ramen");
  assert.equal(recovered[0]?.id, "ChIJ_recovered");
  assert.equal(flakyStats.l3GooglePlacesCalls, 2);
  const cachedAfterRecovery = await flakySearch("Flaky Recovery Ramen");
  assert.equal(cachedAfterRecovery[0]?.id, "ChIJ_recovered");
  assert.equal(flakyStats.l1BurstCacheHits, 1);

  // 3. Degenerate coordinates / empty address in L1a catalog and L1b Amap must be rejected and fall through to L3.
  for (const [lat, lng] of [[0, 0], [91, 121], [-91, 121], [25, 181], [25, -181], [Number.NaN, 121], [25, Number.POSITIVE_INFINITY]] as const) {
    const badCatalog = makeCatalogDetail({
      name: "阿城鵝肉",
      address: "104台北市中山區吉林路105號",
      city: "taipei",
      lat,
      lng,
    });
    assert.equal(catalogMatchSupportsQuery("阿城鵝肉 吉林路105號", badCatalog), false, `coord (${lat},${lng}) must be rejected`);
  }

  const degenerateAmapStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const degenerateAmapSearch = createCostOptimizedPlaceSearch({
    chinaResolver: async () => [
      {
        provider: "amap",
        id: "B0FF_ZERO",
        name: "Null Island Place",
        address: "上海市黄浦区1号",
        pname: "上海市",
        cityname: "上海市",
        latitude: 0,
        longitude: 0,
        rating: null,
        reviewCount: null,
        priceLevel: null,
        types: [],
        coordinateSystem: "WGS84",
        mapURL: "https://uri.amap.com/marker",
        photoUrls: [],
      },
      {
        provider: "amap",
        id: "B0FF_NO_ADDR",
        name: "Empty Address Place",
        address: "   ",
        pname: "上海市",
        cityname: "上海市",
        latitude: 31.236,
        longitude: 121.477,
        rating: null,
        reviewCount: null,
        priceLevel: null,
        types: [],
        coordinateSystem: "WGS84",
        mapURL: "https://uri.amap.com/marker",
        photoUrls: [],
      },
    ],
    googleSearch: async (q) => [{ id: "ChIJ_safe_l3", name: q, address: "上海市黄浦区1号", latitude: 31.236, longitude: 121.477 }],
    stats: degenerateAmapStats,
  });
  const safeRes = await degenerateAmapSearch("上海 測試餐廳");
  assert.equal(safeRes[0]?.id, "ChIJ_safe_l3");
  assert.equal(degenerateAmapStats.l1ChinaAmapHits, 0);
  assert.equal(degenerateAmapStats.l3GooglePlacesCalls, 1);

  // 4. Degenerate cache config (NaN TTL, NaN/Infinity maxEntries) stays finite & LRU-bounded.
  let clock = 1_000_000;
  const nanStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const nanConfigSearch = createCostOptimizedPlaceSearch({
    burstCacheTtlMs: Number.NaN,
    burstCacheMaxEntries: Number.NaN,
    now: () => clock,
    googleSearch: async (q) => [{ id: `id_${q}`, name: q, address: "1 Test St", latitude: 25.03, longitude: 121.52 }],
    stats: nanStats,
  });
  await nanConfigSearch("NaN Guard Cafe");
  await nanConfigSearch("NaN Guard Cafe");
  assert.equal(nanStats.l3GooglePlacesCalls, 1);
  assert.equal(nanStats.l1BurstCacheHits, 1);
  clock += 16 * 60 * 1000; // past default 15 min TTL
  await nanConfigSearch("NaN Guard Cafe");
  assert.equal(nanStats.l3GooglePlacesCalls, 2);

  // LRU eviction bound test (min bound = 16).
  const lruStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const lruSearch = createCostOptimizedPlaceSearch({
    burstCacheMaxEntries: 16,
    googleSearch: async (q) => [{ id: `id_${q}`, name: q, address: "1 Test St", latitude: 25.03, longitude: 121.52 }],
    stats: lruStats,
  });
  for (let i = 0; i < 17; i += 1) {
    await lruSearch(`Bounded Shop ${i}`);
  }
  assert.equal(lruStats.l3GooglePlacesCalls, 17);
  // Shop 0 was evicted by Shop 16; Shop 16 is still cached.
  await lruSearch("Bounded Shop 16");
  assert.equal(lruStats.l1BurstCacheHits, 1);
  await lruSearch("Bounded Shop 0");
  assert.equal(lruStats.l3GooglePlacesCalls, 18);
});

test("Codex P1 (PRRT_kwDOTYZUp87DfVE7): domestic Amap GCJ-02 matches convert to WGS84 while international WGS84 stays unchanged", async () => {
  const cities = [
    { label: "Shanghai", query: "上海 萊萊小籠 天津路506號", gcjLat: 31.236, gcjLng: 121.477 },
    { label: "Beijing", query: "北京 三里屯 四季民福烤鴨", gcjLat: 39.934, gcjLng: 116.454 },
    { label: "Chengdu", query: "成都 春熙路 火鍋", gcjLat: 30.657, gcjLng: 104.081 },
    { label: "Chongqing", query: "重慶 解放碑 洪崖洞", gcjLat: 29.562, gcjLng: 106.585 },
  ];

  for (const city of cities) {
    const expectedWgs = gcj02ToWgs84(city.gcjLat, city.gcjLng);
    const makeAmapResponse = () =>
      Response.json({
        status: "1",
        pois: [
          {
            id: `B0FF_${city.label}`,
            name: `${city.label} Test Venue`,
            address: `${city.label} Main Road 1`,
            pname: city.label,
            cityname: city.label,
            location: `${city.gcjLng},${city.gcjLat}`,
            type: "餐饮服务",
          },
        ],
      });

    // Domestic Amap key returns GCJ-02 -> adapter must convert to WGS84.
    const domesticSearch = createCostOptimizedPlaceSearch({
      chinaConfig: {
        usageAuthorized: true,
        domesticApiKey: "dom-key",
        fetcher: async () => makeAmapResponse(),
      },
      googleSearch: async () => { throw new Error("L3 must not run"); },
    });
    const domesticRes = await domesticSearch(city.query);
    assert.equal(domesticRes.length, 1, `${city.label} domestic hit`);
    assert.ok(
      Math.abs(domesticRes[0]!.latitude - city.gcjLat) > 1e-4
      || Math.abs(domesticRes[0]!.longitude - city.gcjLng) > 1e-4,
      `${city.label} domestic GCJ-02 must be shifted to WGS84`,
    );
    assert.ok(Math.abs(domesticRes[0]!.latitude - expectedWgs.latitude) < 1e-7, `${city.label} WGS84 lat`);
    assert.ok(Math.abs(domesticRes[0]!.longitude - expectedWgs.longitude) < 1e-7, `${city.label} WGS84 lng`);
    const roundTrip = wgs84ToGcj02(domesticRes[0]!.latitude, domesticRes[0]!.longitude);
    assert.ok(Math.abs(roundTrip.latitude - city.gcjLat) < 1e-5, `${city.label} round-trip lat`);
    assert.ok(Math.abs(roundTrip.longitude - city.gcjLng) < 1e-5, `${city.label} round-trip lng`);

    // International Amap key returns WGS84 -> adapter must NOT double-convert.
    const intlSearch = createCostOptimizedPlaceSearch({
      chinaConfig: {
        usageAuthorized: true,
        internationalApiKey: "intl-key",
        fetcher: async () => makeAmapResponse(),
      },
      googleSearch: async () => { throw new Error("L3 must not run"); },
    });
    const intlRes = await intlSearch(city.query);
    assert.equal(intlRes.length, 1, `${city.label} international hit`);
    assert.equal(intlRes[0]!.latitude, city.gcjLat, `${city.label} WGS84 lat must remain exact`);
    assert.equal(intlRes[0]!.longitude, city.gcjLng, `${city.label} WGS84 lng must remain exact`);
  }

  // Invalid GCJ-02 coordinates must still be rejected and fall through to L3.
  const badGcjStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const badGcjSearch = createCostOptimizedPlaceSearch({
    chinaResolver: async () => [
      {
        provider: "amap",
        id: "B0FF_BAD_GCJ",
        name: "Bad Coords",
        address: "上海市黄浦区1号",
        pname: "上海市",
        cityname: "上海市",
        latitude: 0,
        longitude: 0,
        rating: null,
        reviewCount: null,
        priceLevel: null,
        types: [],
        coordinateSystem: "GCJ-02",
        mapURL: "https://uri.amap.com/marker",
        photoUrls: [],
      },
    ],
    googleSearch: async (q) => [{ id: "ChIJ_l3_fallback", name: q, address: "上海市黄浦区1号", latitude: 31.236, longitude: 121.477 }],
    stats: badGcjStats,
  });
  const badRes = await badGcjSearch("上海 測試壞座標");
  assert.equal(badRes[0]?.id, "ChIJ_l3_fallback");
  assert.equal(badGcjStats.l1ChinaAmapHits, 0);
  assert.equal(badGcjStats.l3GooglePlacesCalls, 1);
});

test("Codex P2 (PRRT_kwDOTYZUp87DfVE-): catalog localized names & aliases pass congruent corroboration while preserving branch safety", async () => {
  const hongyaPackEntry = makeCatalogDetail({
    id: "svp_chongqing_poi_3d07bfbf",
    googlePlaceId: null,
    name: "洪崖洞民俗風貌區",
    localizedNames: {
      zh_hant: "洪崖洞民俗風貌區",
      zh_hans: "洪崖洞",
      en: "Hongya Cave",
    },
    aliases: ["Hongya Cave", "洪崖洞"],
    address: "No.22 Shaanxi Road, Yuzhong Distric",
    city: "chongqing",
    district: "渝中區",
    lat: 29.562578,
    lng: 106.585983,
  });

  const lailaiPackEntry = makeCatalogDetail({
    id: "svp_shanghai_lailai",
    googlePlaceId: null,
    name: "萊萊小籠",
    localizedNames: {
      zh_hant: "萊萊小籠",
      zh_hans: "莱莱小笼",
      en: "Lai Lai Xiaolongbao",
    },
    aliases: ["莱莱小笼", "Lai Lai Xiaolongbao"],
    address: "上海市黄浦区天津路506号",
    city: "shanghai",
    lat: 31.236,
    lng: 121.477,
  });

  const localizedCases = [
    {
      label: "English localized name (Hongya Cave -> 洪崖洞民俗風貌區)",
      detail: hongyaPackEntry,
      caption: "Visited Hongya Cave in Chongqing tonight!",
      venueName: "Hongya Cave",
      expectedCanonical: "洪崖洞民俗風貌區",
      expectedLat: 29.562578,
      expectedLng: 106.585983,
    },
    {
      label: "Simplified Chinese alias (洪崖洞 -> 洪崖洞民俗風貌區)",
      detail: hongyaPackEntry,
      caption: "重慶必去 洪崖洞",
      venueName: "洪崖洞",
      expectedCanonical: "洪崖洞民俗風貌區",
      expectedLat: 29.562578,
      expectedLng: 106.585983,
    },
    {
      label: "Simplified Chinese localized name (莱莱小笼 -> 萊萊小籠)",
      detail: lailaiPackEntry,
      caption: "上海必吃 莱莱小笼",
      venueName: "莱莱小笼",
      expectedCanonical: "萊萊小籠",
      expectedLat: 31.236,
      expectedLng: 121.477,
    },
  ];

  for (const tc of localizedCases) {
    const stats: PlaceSearchWaterfallStats = {
      l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
    };
    const search = createCostOptimizedPlaceSearch({
      canonicalStore: { matchPlace: async () => tc.detail },
      googleSearch: async () => { throw new Error(`L3 must not run for ${tc.label}`); },
      stats,
    });
    const semantic = await analyzeSocialCaption(
      { caption: tc.caption },
      {
        extract: async () => ({
          venues: [
            {
              name: { value: tc.venueName, quote: tc.venueName, source: "caption" },
              branch: null,
              address: null,
              transport: null,
            },
          ],
        }),
        search,
      },
    );
    assert.equal(semantic.status, "ready", tc.label);
    assert.equal(semantic.venues[0]?.mapStatus, "matched", `${tc.label} must not be marked conflict`);
    assert.equal(semantic.venues[0]?.matches[0]?.name, tc.expectedCanonical, tc.label);
    assert.equal(stats.l1CatalogHits, 1, tc.label);
    assert.equal(stats.l3GooglePlacesCalls, 0, tc.label);

    const candidates = semanticRecoveryCandidates(semantic, "https://www.threads.com/@travel/post/1");
    assert.equal(candidates.length, 1, tc.label);
    assert.equal(candidates[0]?.name, tc.expectedCanonical, tc.label);
    assert.equal(candidates[0]?.latitude, tc.expectedLat, tc.label);
    assert.equal(candidates[0]?.longitude, tc.expectedLng, tc.label);
    assert.equal(candidates[0]?.placeProvider, "catalog", tc.label);
    assert.equal(candidates[0]?.placeId, undefined, `${tc.label}: non-Google catalog entry must not emit Google placeId`);
  }

  // Negative safety counterexample: brand-only alias MUST NOT bypass branch corroboration when no address is provided.
  const wrongBranchResult = await analyzeSocialCaption(
    { caption: "鼎泰豐 南西店" },
    {
      extract: async () => ({
        venues: [
          {
            name: { value: "鼎泰豐", quote: "鼎泰豐", source: "caption" },
            branch: { value: "南西店", quote: "南西店", source: "caption" },
            address: null,
            transport: null,
          },
        ],
      }),
      search: async () => [
        {
          id: "svp_dtf_xinyi",
          provider: "catalog",
          name: "鼎泰豐 信義本店",
          alternateNames: ["鼎泰豐", "Din Tai Fung", "", "bad\u0000alias"],
          address: "106台北市大安區信義路二段194號",
          latitude: 25.0339,
          longitude: 121.5298,
        },
      ],
    },
  );
  assert.equal(wrongBranchResult.venues[0]?.mapStatus, "conflict", "brand-only alias must not match wrong branch");
  assert.deepEqual(wrongBranchResult.venues[0]?.matches[0]?.alternateNames, ["鼎泰豐", "Din Tai Fung"]);
});

test("Codex P2 (PRRT_kwDOTYZUp87Dfafq): ambiguous multi-record catalog queries preserve ambiguity while unique or address-disambiguated queries match cleanly from L1a", async () => {
  // 1. Real checked-in canonical pack repro: Ren He Guan (Zhaojiabang Rd) maps to 2 distinct records with different addresses.
  const packPath = fileURLToPath(new URL("../data/canonical-social-pack.json", import.meta.url));
  const realPackStore = new FileCanonicalSocialPlacesStore(packPath);
  const realPackStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const realPackSearch = createCostOptimizedPlaceSearch({
    canonicalStore: realPackStore,
    googleSearch: async () => { throw new Error("L3 Google must not run for L1a pack matches"); },
    stats: realPackStats,
  });

  // (a) Ambiguous no-address query on real pack -> returns BOTH records -> analyzeSocialCaption marks "ambiguous" (NEVER false "matched").
  const ambiguousSemantic = await analyzeSocialCaption(
    { caption: "Shanghai dinner at Ren He Guan (Zhaojiabang Rd)" },
    {
      extract: async () => ({
        venues: [
          {
            name: { value: "Ren He Guan (Zhaojiabang Rd)", quote: "Ren He Guan (Zhaojiabang Rd)", source: "caption" },
            branch: null,
            address: null,
            transport: null,
          },
        ],
      }),
      search: realPackSearch,
    },
  );
  assert.equal(ambiguousSemantic.status, "ready");
  assert.equal(ambiguousSemantic.venues[0]?.mapStatus, "ambiguous", "two distinct catalog records without address must stay ambiguous");
  assert.equal(ambiguousSemantic.venues[0]?.matches.length, 2);
  assert.equal(realPackStats.l1CatalogHits, 1);
  assert.equal(realPackStats.l3GooglePlacesCalls, 0);

  const ambiguousCandidates = semanticRecoveryCandidates(ambiguousSemantic, "https://www.threads.com/@shanghai/post/1");
  assert.equal(ambiguousCandidates.length, 1);
  assert.equal(ambiguousCandidates[0]?.latitude, undefined, "no-address ambiguous catalog match must not pick one record's coordinates");
  assert.equal(
    ambiguousCandidates[0]?.evidence.filter((line) => line.startsWith("Conflicting map alternative:")).length,
    2,
  );

  // (b) Address-disambiguated query on real pack -> narrows 2 records down to the exact 407號 record -> "matched" at $0.00!
  const disambiguatedSemantic = await analyzeSocialCaption(
    { caption: "Ren He Guan (Zhaojiabang Rd)\n上海市徐匯區肇嘉浜路407號" },
    {
      extract: async () => ({
        venues: [
          {
            name: { value: "Ren He Guan (Zhaojiabang Rd)", quote: "Ren He Guan (Zhaojiabang Rd)", source: "caption" },
            branch: null,
            address: { value: "上海市徐匯區肇嘉浜路407號", quote: "上海市徐匯區肇嘉浜路407號", source: "caption" },
            transport: null,
          },
        ],
      }),
      search: realPackSearch,
    },
  );
  assert.equal(disambiguatedSemantic.status, "ready");
  assert.equal(disambiguatedSemantic.venues[0]?.mapStatus, "matched", "explicit door number disambiguates to the single matching record");
  assert.equal(disambiguatedSemantic.venues[0]?.matches.length, 1);
  assert.match(disambiguatedSemantic.venues[0]!.matches[0]!.address, /407/);
  assert.equal(realPackStats.l3GooglePlacesCalls, 0);

  // (c) Unique single-record query on real pack (Hongya Cave) -> still returns single match cleanly from L1a at $0.00!
  const uniqueSemantic = await analyzeSocialCaption(
    { caption: "Night view at Hongya Cave in Chongqing" },
    {
      extract: async () => ({
        venues: [
          {
            name: { value: "Hongya Cave", quote: "Hongya Cave", source: "caption" },
            branch: null,
            address: null,
            transport: null,
          },
        ],
      }),
      search: realPackSearch,
    },
  );
  assert.equal(uniqueSemantic.status, "ready");
  assert.equal(uniqueSemantic.venues[0]?.mapStatus, "matched");
  assert.equal(uniqueSemantic.venues[0]?.matches.length, 1);
  assert.equal(uniqueSemantic.venues[0]?.matches[0]?.name, "洪崖洞民俗風貌區");
  assert.equal(realPackStats.l3GooglePlacesCalls, 0);

  // 2. Parameterized multi-branch synthetic store table: verifies multi-hit ambiguity, branch disambiguation, and door-number disambiguation.
  const branchA = makeCatalogDetail({
    id: "svp_branch_a",
    googlePlaceId: null,
    name: "阿城鵝肉 吉林店",
    aliases: ["阿城鵝肉"],
    address: "104台北市中山區吉林路105號",
    city: "taipei",
    district: "中山區",
    lat: 25.0551,
    lng: 121.5302,
  });
  const branchB = makeCatalogDetail({
    id: "svp_branch_b",
    googlePlaceId: null,
    name: "阿城鵝肉 土城總店",
    aliases: ["阿城鵝肉"],
    address: "236新北市土城區清水路78號",
    city: "new_taipei",
    district: "土城區",
    lat: 24.9834,
    lng: 121.4591,
  });
  const multiStore = {
    matchPlace: async () => branchA,
    matchPlaces: async () => [branchA, branchB],
  };

  for (const tc of [
    { label: "ambiguous brand-only query returns both branches", query: "阿城鵝肉", expectedIds: ["svp_branch_a", "svp_branch_b"] },
    { label: "branch qualifier disambiguates to single match", query: "阿城鵝肉 吉林店", expectedIds: ["svp_branch_a"] },
    { label: "door number disambiguates to single match", query: "阿城鵝肉 清水路78號", expectedIds: ["svp_branch_b"] },
    { label: "city hint disambiguates to single match", query: "台北 阿城鵝肉", expectedIds: ["svp_branch_a"] },
  ]) {
    const search = createCostOptimizedPlaceSearch({
      canonicalStore: multiStore,
      googleSearch: async () => { throw new Error(`L3 must not run for: ${tc.label}`); },
    });
    const hits = await search(tc.query);
    assert.deepEqual(hits.map((h) => h.id), tc.expectedIds, tc.label);
  }
});

test("Codex P2 (PRRT_kwDOTYZUp87Dfxaq): zh-Hans/zh-Hant address corroboration matches in L1a and non-corroborating catalog addresses fall back cleanly to Amap/Google", async () => {
  // 1. Parameterized Simplified <-> Traditional address agreement table + strict negative counterexamples.
  for (const [expected, actual, shouldAgree] of [
    ["上海市徐汇区肇嘉浜路407号", "上海市徐匯區肇嘉浜路407號", true],
    ["台北市大安区信义路二段194号", "106台北市大安區信義路二段194號", true],
    ["台北市信义区松寿路20号二楼", "110台灣臺北市信義區西村里松壽路20號二樓", true],
    ["广州市天河区体育东路100号", "廣州市天河區體育東路100號", true],
    ["重庆市渝中区陕西路22号", "重慶市渝中區陝西路22號", true],
    // Strict negative counterexamples: wrong door number, unit, or street MUST NOT match.
    ["上海市徐汇区肇嘉浜路408号", "上海市徐匯區肇嘉浜路407號", false],
    ["上海市徐汇区肇嘉浜路407号之1", "上海市徐匯區肇嘉浜路407號", false],
    ["上海市徐汇区东安路407号", "上海市徐匯區肇嘉浜路407號", false],
    ["重庆市渝中区陕西路22号", "No.22 Shaanxi Road, Yuzhong Distric", false],
  ] as const) {
    assert.equal(addressesAgree(expected, actual), shouldAgree, `addressesAgree(${expected}, ${actual})`);
  }

  // 2. Exact checked-in pack repro: Simplified Chinese address matches Traditional Chinese catalog record cleanly at $0.00.
  const packPath = fileURLToPath(new URL("../data/canonical-social-pack.json", import.meta.url));
  const realPackStore = new FileCanonicalSocialPlacesStore(packPath);
  const zhHansStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const zhHansSearch = createCostOptimizedPlaceSearch({
    canonicalStore: realPackStore,
    chinaResolver: async () => { throw new Error("L1b Amap must not run when L1a catalog corroborates Simplified address"); },
    googleSearch: async () => { throw new Error("L3 Google must not run when L1a catalog corroborates Simplified address"); },
    stats: zhHansStats,
  });

  const zhHansResult = await analyzeSocialCaption(
    { caption: "Ren He Guan (Zhaojiabang Rd)\n上海市徐汇区肇嘉浜路407号" },
    {
      extract: async () => ({
        venues: [
          {
            name: { value: "Ren He Guan (Zhaojiabang Rd)", quote: "Ren He Guan (Zhaojiabang Rd)", source: "caption" },
            branch: null,
            address: { value: "上海市徐汇区肇嘉浜路407号", quote: "上海市徐汇区肇嘉浜路407号", source: "caption" },
            transport: null,
          },
        ],
      }),
      search: zhHansSearch,
    },
  );
  assert.equal(zhHansResult.status, "ready");
  assert.equal(zhHansResult.venues[0]?.mapStatus, "matched", "Simplified address must corroborate Traditional catalog address");
  assert.equal(zhHansResult.venues[0]?.matches.length, 1);
  assert.equal(zhHansResult.venues[0]?.matches[0]?.address, "上海市徐匯區肇嘉浜路407號");
  assert.equal(zhHansStats.l1CatalogHits, 1);
  assert.equal(zhHansStats.l1ChinaAmapHits, 0);
  assert.equal(zhHansStats.l3GooglePlacesCalls, 0);

  // 3. Cross-language / non-corroborating catalog address MUST NOT short-circuit to dead-end conflict; falls through to L1b Amap.
  const fallbackStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0, l1ChinaAmapHits: 0, l1BurstCacheHits: 0, l1InFlightCoalesced: 0, l3GooglePlacesCalls: 0,
  };
  const fallbackSearch = createCostOptimizedPlaceSearch({
    canonicalStore: realPackStore,
    chinaResolver: async () => [
      {
        provider: "amap",
        id: "B0FF_HONGYA_22",
        name: "洪崖洞",
        address: "重庆市渝中区陕西路22号",
        pname: "重庆市",
        cityname: "重庆市",
        latitude: 29.562578,
        longitude: 106.585983,
        rating: null,
        reviewCount: null,
        priceLevel: null,
        types: ["风景名胜"],
        coordinateSystem: "WGS84",
        mapURL: "https://uri.amap.com/marker?position=106.585983,29.562578",
        photoUrls: [],
      },
    ],
    googleSearch: async () => { throw new Error("L3 Google must not run when L1b Amap resolves fallback"); },
    stats: fallbackStats,
  });

  const fallbackResult = await analyzeSocialCaption(
    { caption: "洪崖洞\n重庆市渝中区陕西路22号" },
    {
      extract: async () => ({
        venues: [
          {
            name: { value: "洪崖洞", quote: "洪崖洞", source: "caption" },
            branch: null,
            address: { value: "重庆市渝中区陕西路22号", quote: "重庆市渝中区陕西路22号", source: "caption" },
            transport: null,
          },
        ],
      }),
      search: fallbackSearch,
    },
  );
  assert.equal(fallbackResult.status, "ready");
  assert.equal(fallbackResult.venues[0]?.mapStatus, "matched", "non-corroborating English catalog address must fall through to Amap instead of conflict");
  assert.equal(fallbackResult.venues[0]?.matches[0]?.provider, "amap");
  assert.equal(fallbackResult.venues[0]?.matches[0]?.latitude, 29.562578);
  assert.equal(fallbackStats.l1CatalogHits, 0);
  assert.equal(fallbackStats.l1ChinaAmapHits, 1);
  assert.equal(fallbackStats.l3GooglePlacesCalls, 0);
});
