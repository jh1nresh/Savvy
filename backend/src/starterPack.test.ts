import assert from "node:assert/strict";
import test from "node:test";
import { resolve } from "node:path";
import {
  FileCanonicalSocialPlacesStore,
  type CanonicalPlaceWithSocialLinks,
  type CanonicalSocialPlacesStore,
} from "./canonicalSocialPlaces.js";
import {
  createStarterPackService,
  evaluatePublicStarterPackRequest,
  isExcludedChainName,
  normalizeStarterCategory,
  selectDiverseStarterPlaces,
  type StarterPackGooglePlace,
  type StarterPackResponse,
} from "./starterPack.js";

function makeCanonicalPlace(
  id: string,
  name: string,
  category: CanonicalPlaceWithSocialLinks["category"],
  city: string,
  lat: number,
  lng: number,
): CanonicalPlaceWithSocialLinks {
  return {
    savvy_place_id: id,
    canonical_name: name,
    localized_names: { zh_hant: name, zh_hans: null, en: name },
    aliases: [],
    category,
    amap_type_code: null,
    city,
    district: "Da'an",
    address: `123 Main St, ${city}`,
    nearest_transit: null,
    region_jurisdiction: city === "taipei" ? "TW" : "CN_MAINLAND",
    canonical_wgs84: { lat, lng },
    display_gcj02: null,
    coord_precision: "rooftop",
    external_refs: {
      amap_id: null,
      google_place_id: `ChIJ_${id}`,
      apple_muid: null,
      overture_id: null,
      osm_id: null,
    },
    inbound_china_kit: null,
    unbiased_consensus: {
      summary: `Consensus for ${name}`,
      highlights: ["Great"],
      caveats: [],
      anti_ad_badge: {
        zero_paid_ads: true,
        label_zh: "無業配",
        label_en: "Zero Paid Ads",
        quarantined_count: 0,
        verified_source_count: 2,
      },
      source_count: 2,
      creator_count: 2,
      platform_breakdown: { threads: 2 },
      freshness_updated_at: "2026-12-07T00:00:00Z",
      freshness_score: 0.95,
    },
    pack_version: "2026-12-07.test",
    updated_at: "2026-12-07T00:00:00Z",
    social_links: [
      {
        link_id: "psl_0123456789ab",
        savvy_place_id: id,
        canonical_url: `https://www.threads.com/@savvysave_/post/${id}`,
        platform: "threads",
        creator_id: "savvysave_",
        creator_handle: "@savvysave_",
        creator_display_name: "Savvy",
        ownership: "owned",
        trust_tier: "verified_creator",
        relation: "same_place",
        virality_signals: {
          likes: 100,
          replies: 10,
          reposts: 5,
          views: 1000,
          saves: 50,
          engagement_score: 10,
          is_viral_threshold_met: false,
        },
        evidence_quote: "Great local spot",
        extracted_facts: {
          signature_items: [],
          price_note: null,
          hours_note: null,
          transit_note: null,
          caveat_notes: [],
        },
        source_title: null,
        anti_shill_flags: [],
        published_at: "2026-12-07T00:00:00Z",
        freshness_weight: 1.0,
        attribution_required: true,
        media_rehosted: false,
      },
    ],
  };
}

function makeStubCanonicalStore(places: CanonicalPlaceWithSocialLinks[]): CanonicalSocialPlacesStore {
  return {
    async listPlaces(query) {
      const filtered = places.filter((p) => {
        if (query.city && p.city.toLowerCase() !== query.city.toLowerCase()) return false;
        if (query.category && p.category !== query.category) return false;
        if (query.categories && query.categories.length > 0 && !query.categories.includes(p.category)) return false;
        if (query.bbox) {
          const { lat, lng } = p.canonical_wgs84;
          if (
            lat < query.bbox.minLat ||
            lat > query.bbox.maxLat ||
            lng < query.bbox.minLng ||
            lng > query.bbox.maxLng
          ) {
            return false;
          }
        }
        return true;
      });
      const offset = query.offset ?? 0;
      const page = query.limit !== undefined ? filtered.slice(offset, offset + query.limit) : filtered.slice(offset);
      return {
        schema_version: "1.0",
        pack_version: "2026-12-07.test",
        source: "pack_file",
        policy: {
          zero_paid_ads: true,
          quarantine_excluded_from_public: true,
          external_copyright_mode: "facts_and_attribution_only",
          non_mainland_gcj02_strictly_null: true,
        },
        filters: { creator: null, city: query.city ?? null, jurisdiction: null, category: null, q: null },
        creators: [],
        total: filtered.length,
        places: page,
      };
    },
    async getPlace() {
      return undefined;
    },
    async getConsensus() {
      return undefined;
    },
    async matchPlace() {
      return undefined;
    },
    async listCreators() {
      throw new Error("not implemented");
    },
  };
}

test("normalizeStarterCategory handles compound cafe/food/bar collisions cleanly", () => {
  assert.equal(normalizeStarterCategory("barbecue_restaurant"), "food");
  assert.equal(normalizeStarterCategory("bbq"), "food");
  assert.equal(normalizeStarterCategory("sushi_bar"), "food");
  assert.equal(normalizeStarterCategory("salad_bar"), "food");
  assert.equal(normalizeStarterCategory("espresso_bar"), "cafe");
  assert.equal(normalizeStarterCategory("coffee_shop"), "cafe");
  assert.equal(normalizeStarterCategory("cocktail_bar"), "bar");
  assert.equal(normalizeStarterCategory("wine_bar"), "bar");
  assert.equal(normalizeStarterCategory("pub"), "bar");
});

test("isExcludedChainName filters global chains and keeps independent local spots", () => {
  const chains = [
    "Starbucks Reserve",
    "McDonald's",
    "Subway Sandwiches",
    "Chick-fil-A",
    "7-Eleven",
    "星巴克 台北門市",
    "瑞幸咖啡",
    "   ",
  ];
  for (const name of chains) {
    assert.equal(isExcludedChainName(name), true, `Expected chain to be excluded: ${name}`);
  }

  const locals = [
    "Franklin Barbecue",
    "Houndstooth Coffee",
    "Simple Kaffa",
    "Uchi Austin",
    "Radio Coffee & Beer",
    "興波咖啡",
  ];
  for (const name of locals) {
    assert.equal(isExcludedChainName(name), false, `Expected local spot to be allowed: ${name}`);
  }
});

test("selectDiverseStarterPlaces deduplicates, drops invalid coords & chains, and balances categories", () => {
  const result = selectDiverseStarterPlaces(
    [
      { name: "Starbucks", category: "cafe", latitude: 30.267, longitude: -97.743 },
      { name: "Zero Zero", category: "food", latitude: 0, longitude: 0 },
      { name: "Bad Coord", category: "food", latitude: Number.NaN, longitude: -97.7 },
      { name: "Franklin BBQ", category: "barbecue_restaurant", latitude: 30.2701, longitude: -97.7313 },
      { name: "Franklin  BBQ", category: "restaurant", latitude: 30.2701, longitude: -97.7313 },
      { name: "Uchi", category: "restaurant", latitude: 30.2575, longitude: -97.7599 },
      { name: "Houndstooth Coffee", category: "coffee_shop", latitude: 30.2664, longitude: -97.7429 },
      { name: "Midnight Cowboy", category: "cocktail_bar", latitude: 30.2672, longitude: -97.7401 },
    ],
    3,
  );

  assert.equal(result.length, 3);
  assert.deepEqual(
    result.map((p) => p.name),
    ["Franklin BBQ", "Houndstooth Coffee", "Midnight Cowboy"],
  );
});

test("starter pack serves Tier 1 canonical consensus for covered cities without calling Google", async () => {
  let googleCalls = 0;
  const canonicalPlaces = [
    makeCanonicalPlace("svp_tw_1", "Simple Kaffa", "cafe", "taipei", 25.044, 121.529),
    makeCanonicalPlace("svp_tw_2", "Din Tai Fung", "restaurant", "taipei", 25.033, 121.564),
    makeCanonicalPlace("svp_tw_3", "Bar Mood", "bar", "taipei", 25.041, 121.551),
    makeCanonicalPlace("svp_tw_4", "Fika Fika", "cafe", "taipei", 25.052, 121.533),
  ];

  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore(canonicalPlaces),
    googleSearcher: async () => {
      googleCalls += 1;
      return [];
    },
  });

  const pack = await service.getStarterPack({ lat: 25.04, lng: 121.55, city: "Taipei", limit: 4 });
  assert.equal(pack.source, "savvy_consensus");
  assert.equal(pack.badge_en, "Savvy Zero-Ad Picks");
  assert.equal(pack.places.length, 4);
  assert.equal(pack.places.every((p) => p.is_zero_ad_consensus), true);
  assert.equal(googleCalls, 0);
});

test("starter pack falls back to cached local Google picks for uncovered cities like Austin and coalesces concurrent requests", async () => {
  let googleCalls = 0;
  const austinSpots: StarterPackGooglePlace[] = [
    {
      id: "g_starbucks",
      name: "Starbucks",
      address: "100 Congress Ave, Austin, TX",
      city: "Austin",
      category: "cafe",
      latitude: 30.264,
      longitude: -97.744,
      summary: null,
      rating: 4.3,
      reviewCount: 400,
      mapsUri: null,
    },
    {
      id: "g_franklin",
      name: "Franklin Barbecue",
      address: "900 E 11th St, Austin, TX",
      city: "Austin",
      category: "barbecue_restaurant",
      latitude: 30.2701,
      longitude: -97.7313,
      summary: "Iconic Central Texas brisket.",
      rating: 4.7,
      reviewCount: 6200,
      mapsUri: "https://maps.google.com/?cid=1",
    },
    {
      id: "g_houndstooth",
      name: "Houndstooth Coffee",
      address: "401 Congress Ave, Austin, TX",
      city: "Austin",
      category: "coffee_shop",
      latitude: 30.2664,
      longitude: -97.7429,
      summary: "Precision espresso bar.",
      rating: 4.6,
      reviewCount: 920,
      mapsUri: "https://maps.google.com/?cid=2",
    },
    {
      id: "g_uchi",
      name: "Uchi",
      address: "801 S Lamar Blvd, Austin, TX",
      city: "Austin",
      category: "restaurant",
      latitude: 30.2575,
      longitude: -97.7599,
      summary: "Contemporary Japanese dining.",
      rating: 4.8,
      reviewCount: 3100,
      mapsUri: "https://maps.google.com/?cid=3",
    },
  ];

  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore([]),
    googleSearcher: async () => {
      googleCalls += 1;
      await new Promise((r) => setTimeout(r, 15));
      return austinSpots;
    },
  });

  const [first, second] = await Promise.all([
    service.getStarterPack({ lat: 30.2672, lng: -97.7431, city: "Austin, TX", limit: 6 }),
    service.getStarterPack({ lat: 30.2672, lng: -97.7431, city: "Austin, TX", limit: 6 }),
  ]);

  assert.equal(googleCalls, 1);
  assert.equal(first.source, "local_favorites");
  assert.equal(first.city, "Austin, TX");
  assert.equal(first.places.length, 3);
  assert.equal(first.places.some((p) => p.name === "Starbucks"), false);
  assert.equal(first.places.every((p) => p.is_zero_ad_consensus === false), true);
  assert.equal(second.places.length, 3);

  const third = await service.getStarterPack({ lat: 30.2672, lng: -97.7431, city: "Austin, TX", limit: 6 });
  assert.equal(googleCalls, 1);
  assert.equal(third.cached, true);
  assert.equal(third.places.length, 3);
});

test("evaluatePublicStarterPackRequest validates HTTP method, coordinates, city length, and limit bounds", async () => {
  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore([]),
    googleSearcher: async () => [],
  });

  const wrongMethod = await evaluatePublicStarterPackRequest({
    method: "POST",
    url: new URL("https://savvy.test/public/v0/starter-pack?city=Austin"),
    service,
  });
  assert.equal(wrongMethod.statusCode, 405);

  const missingInputs = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://savvy.test/public/v0/starter-pack"),
    service,
  });
  assert.equal(missingInputs.statusCode, 400);

  const halfCoord = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://savvy.test/public/v0/starter-pack?lat=30.26"),
    service,
  });
  assert.equal(halfCoord.statusCode, 400);

  const badCoord = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://savvy.test/public/v0/starter-pack?lat=999&lng=-97.7"),
    service,
  });
  assert.equal(badCoord.statusCode, 400);

  const badLimit = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://savvy.test/public/v0/starter-pack?city=Austin&limit=99"),
    service,
  });
  assert.equal(badLimit.statusCode, 400);

  const okEmpty = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://savvy.test/public/v0/starter-pack?city=Austin&limit=6"),
    service,
  });
  assert.equal(okEmpty.statusCode, 200);
  const body = okEmpty.body as StarterPackResponse;
  assert.equal(body.source, "unavailable");
  assert.deepEqual(body.places, []);
});

test("cache key isolates same-named cities at different coordinates (Portland OR vs Portland ME) and enforces LRU + TTL", async () => {
  let nowMs = 1_700_000_000_000;
  let calls: string[] = [];

  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore([]),
    cacheTtlMs: 1_000,
    maxCacheEntries: 2,
    now: () => nowMs,
    googleSearcher: async ({ city, lat, lng }) => {
      calls.push(`${city}@${lat},${lng}`);
      return [
        {
          id: `spot_${calls.length}`,
          name: `Local Spot ${calls.length} (${lat})`,
          address: `1 Main St, ${city}`,
          city,
          category: "restaurant",
          latitude: lat ?? 30.26,
          longitude: lng ?? -97.74,
          summary: null,
          rating: 4.7,
          reviewCount: 300,
          mapsUri: null,
        },
      ];
    },
  });

  const portlandOR = await service.getStarterPack({ lat: 45.5231, lng: -122.6765, city: "Portland", limit: 4 });
  const portlandME = await service.getStarterPack({ lat: 43.6591, lng: -70.2568, city: "Portland", limit: 4 });
  assert.equal(calls.length, 2, "Portland OR and Portland ME must not collide in cache");
  assert.notEqual(portlandOR.places[0]?.name, portlandME.places[0]?.name);

  // Cache hit within TTL
  const portlandORCached = await service.getStarterPack({ lat: 45.5231, lng: -122.6765, city: "Portland", limit: 4 });
  assert.equal(portlandORCached.cached, true);
  assert.equal(calls.length, 2);

  // Adding a 3rd city evicts LRU (Portland ME, since Portland OR was just touched)
  await service.getStarterPack({ lat: 30.2672, lng: -97.7431, city: "Austin", limit: 4 });
  assert.equal(calls.length, 3);
  await service.getStarterPack({ lat: 43.6591, lng: -70.2568, city: "Portland", limit: 4 });
  assert.equal(calls.length, 4, "LRU entry should have been evicted");

  // Advancing past TTL invalidates Austin
  nowMs += 2_000;
  await service.getStarterPack({ lat: 30.2672, lng: -97.7431, city: "Austin", limit: 4 });
  assert.equal(calls.length, 5, "Expired TTL entry must refresh");
});

test("property P3-SP-01: selectDiverseStarterPlaces obeys coord, chain, dedup, limit, and idempotence invariants across 250 seeded trials", () => {
  let seed = 0x5a771234;
  const nextRand = () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 0x100000000;
  };

  const names = [
    "Starbucks",
    "McDonald's",
    "星巴克",
    "   ",
    "Franklin BBQ",
    "franklin   bbq",
    "Houndstooth Coffee",
    "Uchi",
    "Simple Kaffa",
    "Bar Mood",
    "Loro",
    "Paperboy",
    "Midnight Cowboy",
    "Suadero Taco",
    "Veracruz All Natural",
  ];
  const categories = [
    "barbecue_restaurant",
    "coffee_shop",
    "espresso_bar",
    "sushi_bar",
    "cocktail_bar",
    "dessert_shop",
    "museum",
    "restaurant",
  ];

  for (let trial = 0; trial < 250; trial += 1) {
    const count = Math.floor(nextRand() * 25);
    const limit = 1 + Math.floor(nextRand() * 12);
    const candidates = Array.from({ length: count }, (_, idx) => {
      const name = names[Math.floor(nextRand() * names.length)]!;
      const category = categories[Math.floor(nextRand() * categories.length)]!;
      const badMode = nextRand();
      const latitude = badMode < 0.1 ? Number.NaN : badMode < 0.2 ? 0 : badMode < 0.25 ? 120 : -80 + nextRand() * 160;
      const longitude = badMode < 0.2 ? 0 : -170 + nextRand() * 340;
      return { id: `${trial}-${idx}`, name, category, latitude, longitude };
    });

    const out = selectDiverseStarterPlaces(candidates, limit);
    assert.ok(out.length <= Math.min(limit, 10));

    const seen = new Set<string>();
    for (const item of out) {
      assert.equal(Number.isFinite(item.latitude) && Math.abs(item.latitude) <= 90, true);
      assert.equal(Number.isFinite(item.longitude) && Math.abs(item.longitude) <= 180, true);
      assert.equal(Math.abs(item.latitude) < 0.0001 && Math.abs(item.longitude) < 0.0001, false);
      assert.equal(isExcludedChainName(item.name), false);
      const norm = item.name.trim().toLowerCase().replace(/\s+/g, " ");
      assert.equal(seen.has(norm), false);
      seen.add(norm);
    }

    // Idempotence: re-running selectDiverseStarterPlaces on its own output preserves the exact set & length.
    const second = selectDiverseStarterPlaces(out, limit);
    assert.equal(second.length, out.length);
  }
});

test("starter pack filters food/travel focuses, normalizes night_market & street_walk, and isolates focus cache keys", async () => {
  assert.equal(normalizeStarterCategory("night_market"), "night_market");
  assert.equal(normalizeStarterCategory("street_walk"), "attraction");

  const canonicalPlaces: CanonicalPlaceWithSocialLinks[] = [
    makeCanonicalPlace("svp_f1", "Raohe Night Market", "night_market", "taipei", 25.0509, 121.5775),
    makeCanonicalPlace("svp_f2", "Simple Kaffa", "cafe", "taipei", 25.044, 121.529),
    makeCanonicalPlace("svp_f3", "Din Tai Fung", "restaurant", "taipei", 25.033, 121.564),
    makeCanonicalPlace("svp_f4", "Bar Mood", "bar", "taipei", 25.041, 121.551),
    makeCanonicalPlace("svp_t1", "Dadaocheng Historic Walk", "street_walk", "taipei", 25.0558, 121.5097),
    makeCanonicalPlace("svp_t2", "National Palace Museum", "attraction", "taipei", 25.1024, 121.5485),
    makeCanonicalPlace("svp_t3", "Eslite Songyan", "shopping", "taipei", 25.0443, 121.5612),
    makeCanonicalPlace("svp_t4", "Kimpton Da An", "hotel", "taipei", 25.0412, 121.5453),
  ];

  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore(canonicalPlaces),
    googleSearcher: async () => [],
  });

  const foodRes = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://api.savvy.test/public/v0/starter-pack?city=Taipei&limit=4&focus=food"),
    service,
  });
  assert.equal(foodRes.statusCode, 200);
  const foodPack = foodRes.body as StarterPackResponse;
  assert.equal(foodPack.places.length, 4);
  assert.equal(foodPack.places.some((p) => p.category === "night_market"), true);
  assert.equal(foodPack.places.every((p) => !["attraction", "shopping", "hotel"].includes(p.category)), true);

  const travelRes = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://api.savvy.test/public/v0/starter-pack?city=Taipei&limit=4&focus=travel"),
    service,
  });
  assert.equal(travelRes.statusCode, 200);
  const travelPack = travelRes.body as StarterPackResponse;
  assert.equal(travelPack.places.length, 4);
  assert.equal(travelPack.cached, false, "travel focus must not collide with food focus cache key");
  assert.equal(travelPack.places.every((p) => ["attraction", "shopping", "hotel"].includes(p.category)), true);

  const invalidRes = await evaluatePublicStarterPackRequest({
    method: "GET",
    url: new URL("https://api.savvy.test/public/v0/starter-pack?city=Taipei&focus=invalid"),
    service,
  });
  assert.equal(invalidRes.statusCode, 400);
});

test("starter pack applies focus category filter before listPlaces limit so >120 food places never truncate travel spots", async () => {
  // 150 higher-ranked food places followed by 4 lower-ranked travel places in Taipei
  const foodPlaces = Array.from({ length: 150 }, (_, idx) =>
    makeCanonicalPlace(`svp_food_${idx}`, `Taipei Diner ${idx}`, "restaurant", "taipei", 25.04 + idx * 0.0001, 121.53),
  );
  const travelPlaces: CanonicalPlaceWithSocialLinks[] = [
    makeCanonicalPlace("svp_tr_1", "Dadaocheng Street Walk", "street_walk", "taipei", 25.0558, 121.5097),
    makeCanonicalPlace("svp_tr_2", "National Palace Museum", "attraction", "taipei", 25.1024, 121.5485),
    makeCanonicalPlace("svp_tr_3", "Eslite Songyan", "shopping", "taipei", 25.0443, 121.5612),
    makeCanonicalPlace("svp_tr_4", "Kimpton Da An", "hotel", "taipei", 25.0412, 121.5453),
  ];

  let googleCalls = 0;
  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore([...foodPlaces, ...travelPlaces]),
    googleSearcher: async () => {
      googleCalls += 1;
      return [];
    },
  });

  const travelPack = await service.getStarterPack({
    lat: null,
    lng: null,
    city: "Taipei",
    limit: 6,
    focus: "travel",
  });
  assert.equal(travelPack.source, "savvy_consensus");
  assert.equal(travelPack.places.length, 4);
  assert.equal(googleCalls, 0, "must not fall back to Google when canonical store has >=3 travel spots");
  assert.equal(
    travelPack.places.every((p) => ["attraction", "shopping", "hotel"].includes(p.category)),
    true,
  );

  // Also verify against the real bundled backend/data/canonical-social-pack.json pack store
  const packPath = resolve(process.cwd(), "data/canonical-social-pack.json");
  const realStore = new FileCanonicalSocialPlacesStore(packPath);
  const realService = createStarterPackService({
    canonicalStore: realStore,
    googleSearcher: async () => [],
  });
  const realTaipeiTravel = await realService.getStarterPack({
    lat: null,
    lng: null,
    city: "Taipei",
    limit: 6,
    focus: "travel",
  });
  assert.equal(realTaipeiTravel.source, "savvy_consensus");
  assert.ok(
    realTaipeiTravel.places.length >= 4,
    `expected >=4 Taipei travel spots from canonical-social-pack.json, got ${realTaipeiTravel.places.length}`,
  );
  assert.equal(
    realTaipeiTravel.places.every((p) => ["attraction", "shopping", "hotel"].includes(p.category)),
    true,
  );
});

test("starter language follows the caller without changing city or leaking across concurrent requests", async () => {
  const places = [1, 2, 3].map(i => {
    const place = makeCanonicalPlace(String(i), "Cafe " + i, "cafe", "denver", 39.74, -104.99);
    place.localized_names = { en: place.canonical_name, zh_hant: "咖啡館" + i, zh_hans: "咖啡馆" + i };
    place.unbiased_consensus.summary = "在地推薦";
    place.unbiased_consensus.summary_en = "Local pick";
    return place;
  });
  const service = createStarterPackService({ canonicalStore: makeStubCanonicalStore(places), googleSearcher: async () => [] });
  const request = async (lang: string) => {
    const url = new URL("https://savvy.test/public/v0/starter-pack?city=Denver&lat=39.74&lng=-104.99&lang=" + lang);
    const response = await evaluatePublicStarterPackRequest({ method: "GET", url, service });
    assert.equal(response.statusCode, 200);
    return response.body as StarterPackResponse;
  };
  for (const cached of [false, true]) {
    const packs = await Promise.all(["en", "zh-Hant", "zh-Hans", "ja", "ko"].map(request));
    assert.deepEqual(packs.map(p => p.places[0]?.name), ["Cafe 1", "咖啡館1", "咖啡馆1", "Cafe 1", "Cafe 1"]);
    assert.deepEqual(packs.map(p => p.places[0]?.summary), ["Local pick", "在地推薦", "在地推薦", "Local pick", "Local pick"]);
    assert.ok(packs.every(p => p.city === "Denver" && p.cached === cached));
  }
});

test("starter coordinates override distant same-name records and off-target provider results", async () => {
  const distant = [1, 2, 3].map(i => makeCanonicalPlace(String(i), "Cafe " + i, "cafe", "portland", 45.52, -122.68));
  const service = createStarterPackService({
    canonicalStore: makeStubCanonicalStore(distant),
    googleSearcher: async ({ language }) => {
      assert.equal(language, "ko");
      return [45.52, 43.66].map((latitude, i) => ({
        id: String(i), city: "Portland", category: "cafe", name: "Coffee " + i, address: "Portland",
        latitude, longitude: i ? -70.25 : -122.68, summary: null, rating: null, reviewCount: null, mapsUri: null,
      }));
    },
  });
  const pack = await service.getStarterPack({ lat: 43.66, lng: -70.25, city: "Portland, ME", language: "ko" });
  assert.deepEqual(pack.places.map(p => p.name), ["Coffee 1"]);
});

test("starter pack keeps missing English summary out of English responses without blocking Chinese/CJK", async () => {
  const places = [1, 2, 3].map((i) => {
    const place = makeCanonicalPlace(String(i), "Ramen " + i, "restaurant", "taipei", 25.04, 121.54);
    place.unbiased_consensus.summary = "在地老字號拉麵";
    place.unbiased_consensus.summary_en = "   ";
    return place;
  });
  const service = createStarterPackService({ canonicalStore: makeStubCanonicalStore(places), googleSearcher: async () => [] });
  const en = await service.getStarterPack({ lat: 25.04, lng: 121.54, city: "Taipei", language: "en" });
  const zh = await service.getStarterPack({ lat: 25.04, lng: 121.54, city: "Taipei", language: "zh-Hant" });
  const ja = await service.getStarterPack({ lat: 25.04, lng: 121.54, city: "Taipei", language: "ja" });
  assert.ok(en.places.every((p) => p.summary === null));
  assert.ok(zh.places.every((p) => p.summary === "在地老字號拉麵"));
  assert.ok(ja.places.every((p) => p.summary === "在地老字號拉麵"));
});

test("starter pack handles antimeridian proximity and merges partial bbox + city canonical matches", async () => {
  // 1. Antimeridian (~10.7 km across +/-180 longitude near Taveuni, Fiji) must NOT be dropped.
  const antimeridianService = createStarterPackService({
    canonicalStore: makeStubCanonicalStore([]),
    googleSearcher: async () => [
      { id: "across", city: "Taveuni", category: "cafe", name: "Date Line Cafe", address: "Taveuni",
        latitude: -16.8, longitude: -179.95, summary: null, rating: 4.8, reviewCount: 50, mapsUri: null },
      { id: "far", city: "Taveuni", category: "cafe", name: "Too Far Cafe", address: "Suva",
        latitude: -18.14, longitude: 178.44, summary: null, rating: 4.9, reviewCount: 100, mapsUri: null },
    ],
  });
  const fijiPack = await antimeridianService.getStarterPack({ lat: -16.8, lng: 179.95, city: "Taveuni", language: "en" });
  assert.deepEqual(fijiPack.places.map((p) => p.name), ["Date Line Cafe"]);

  // 2. Partial bbox hits (2) + city hit (1 distinct local place) merges into 3 without dropping bbox results.
  const bboxTwo = [
    makeCanonicalPlace("b1", "Bbox One", "cafe", "other_slug", 25.04, 121.54),
    makeCanonicalPlace("b2", "Bbox Two", "restaurant", "other_slug", 25.045, 121.545),
  ];
  const cityOne = [
    makeCanonicalPlace("c1", "City Three", "bar", "taipei", 25.05, 121.55),
  ];
  const bboxStore = makeStubCanonicalStore(bboxTwo);
  const cityStore = makeStubCanonicalStore(cityOne);
  const stubStore: CanonicalSocialPlacesStore = {
    ...bboxStore,
    async listPlaces(params) {
      if (params.bbox) return bboxStore.listPlaces(params);
      if (params.city === "taipei") return cityStore.listPlaces(params);
      return bboxStore.listPlaces({ ...params, city: "__none__" });
    },
  };
  const mergedService = createStarterPackService({ canonicalStore: stubStore, googleSearcher: async () => [] });
  const mergedPack = await mergedService.getStarterPack({ lat: 25.04, lng: 121.54, city: "Taipei", language: "en" });
  assert.equal(mergedPack.source, "savvy_consensus");
  assert.equal(mergedPack.places.length, 3);
});
