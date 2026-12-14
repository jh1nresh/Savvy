import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  PublicUrlExtractionCache,
  composeLayeredExtractionCache,
  type ExtractionCacheProvenance,
  type LayeredExtractionCacheStats,
} from "./publicUrlExtractionCache.js";
import { analyzeSocialCaption, type SemanticExtractionCache, type SemanticMapPlace } from "./socialSemanticExtraction.js";
import { createCostOptimizedPlaceSearch, type PlaceSearchWaterfallStats } from "./placeSearchCostWaterfall.js";
import { runSourceSearchRecovery } from "./sourceSearchWorker.js";

const sha256 = (value: string) => createHash("sha256").update(value).digest("hex");

function createMemoryOwnerCache(): SemanticExtractionCache & { store: Map<string, unknown> } {
  const store = new Map<string, unknown>();
  return {
    store,
    load: async (key) => store.get(key),
    save: async (key, raw) => {
      store.set(key, raw);
    },
  };
}

const sampleVenueExtraction = {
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

const verifiedPublic = (url: string): ExtractionCacheProvenance => ({
  kind: "verified_public_fetch",
  verifiedSourceUrl: url,
});

const ownerPrivate: ExtractionCacheProvenance = { kind: "owner_private" };

test("L0 PublicUrlExtractionCache: shares verified public URL fetch across users while strictly isolating owner_private provenance", async () => {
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

  // User A pays 1 extraction call on a verified public fetch
  const resA = await analyzeSocialCaption(
    { caption: "台北必吃 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: composeLayeredExtractionCache({
        ownerCache: ownerA,
        publicCache,
        provenance: verifiedPublic(viralUrlUserA),
        stats: statsA,
      }),
      extract: async () => {
        extractCalls += 1;
        return sampleVenueExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(resA.status, "ready");
  assert.equal(extractCalls, 1);
  assert.equal(statsA.misses, 1);
  assert.equal(statsA.saves, 1);

  // User B shares same public reel with different tracking params -> L0 HIT (0 extra LLM calls!)
  const resB = await analyzeSocialCaption(
    { caption: "台北必吃 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: composeLayeredExtractionCache({
        ownerCache: ownerB,
        publicCache,
        provenance: verifiedPublic(viralUrlUserB),
        stats: statsB,
      }),
      extract: async () => {
        extractCalls += 1;
        return sampleVenueExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(resB.status, "ready");
  assert.equal(extractCalls, 1);
  assert.equal(statsB.l0PublicHits, 1);
  // Owner B's private cache was also warmed for subsequent owner-private hits
  assert.equal(ownerB.store.size, 1);

  // Privacy invariant: owner_private provenance NEVER hits or populates L0, even with identical caption
  const ownerC = createMemoryOwnerCache();
  const statsC: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  const privateCache = composeLayeredExtractionCache({
    ownerCache: ownerC,
    publicCache,
    provenance: ownerPrivate,
    stats: statsC,
  });
  await analyzeSocialCaption(
    { caption: "台北必吃 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: privateCache,
      extract: async () => {
        extractCalls += 1;
        return sampleVenueExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(statsC.l0PublicHits, 0);
  assert.equal(statsC.misses, 1);
  assert.equal(statsC.saves, 1);
  assert.equal(extractCalls, 2);
  assert.equal(ownerC.store.size, 1);

  // Without stats, owner_private returns ownerCache directly (zero wrapper overhead)
  assert.equal(
    composeLayeredExtractionCache({ ownerCache: ownerC, publicCache, provenance: ownerPrivate }),
    ownerC,
  );

  // Expiry invariant: after 30 days TTL, L0 entry expires cleanly
  clock += 31 * 24 * 60 * 60 * 1000;
  const ownerD = createMemoryOwnerCache();
  const statsD: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  const resD = await analyzeSocialCaption(
    { caption: "台北必吃 鼎泰豐 信義本店 信義路二段194號" },
    {
      cache: composeLayeredExtractionCache({
        ownerCache: ownerD,
        publicCache,
        provenance: verifiedPublic(viralUrlUserB),
        stats: statsD,
      }),
      extract: async () => {
        extractCalls += 1;
        return sampleVenueExtraction;
      },
      search: fakeSearch,
    },
  );
  assert.equal(resD.status, "ready");
  assert.equal(statsD.l0PublicHits, 0);
  assert.equal(statsD.misses, 1);
  assert.equal(extractCalls, 3);
});

test("runSourceSearchRecovery provenance gate: allows L0 only for verified server-fetched public posts with zero client-supplied text/OCR", async () => {
  const publicCaption = "台北必吃 鼎泰豐 信義本店 信義路二段194號";
  const resolvedHtml = (url: string, desc: string) =>
    `<html><head><meta property="og:url" content="${url}"><meta property="og:description" content="${desc}"></head><body>${desc}</body></html>`;

  const publicCache = new PublicUrlExtractionCache();
  let extractCalls = 0;

  // Helper wiring identical to server.ts
  const runRecovery = async (
    ownerCache: SemanticExtractionCache,
    stats: LayeredExtractionCacheStats,
    input: Parameters<typeof runSourceSearchRecovery>[0],
    options: {
      resolvedUrl?: string;
      status?: "resolved" | "blocked_login" | "expired" | "opaque_unresolved";
      html?: string;
    } = {},
  ) => {
    const resolvedUrl = options.resolvedUrl ?? input.sourceUrl ?? "https://www.instagram.com/reel/PUBLIC99/";
    const status = options.status ?? "resolved";
    const html = options.html ?? (status === "resolved" ? resolvedHtml(resolvedUrl, publicCaption) : "<html><title>Login</title></html>");
    const observedProvenances: ExtractionCacheProvenance[] = [];

    const output = await runSourceSearchRecovery(input, async () => html, async () => [], {
      includeMediaEvidence: false,
      sourceDocumentResolver: async (url) => ({
        html,
        resolution: {
          originalURL: url,
          resolvedURL: resolvedUrl,
          redirectChain: [url, ...(resolvedUrl === url ? [] : [resolvedUrl])],
          status,
          ...(status === "resolved" ? { caption: publicCaption } : {}),
        },
      }),
      semanticAnalyzer: (source, context) => {
        const provenance = context?.provenance ?? ownerPrivate;
        observedProvenances.push(provenance);
        return analyzeSocialCaption(source, {
          cache: composeLayeredExtractionCache({
            ownerCache,
            publicCache,
            provenance,
            stats,
          }),
          extract: async () => {
            extractCalls += 1;
            return {
              venues: [
                {
                  name: { value: "鼎泰豐", quote: "鼎泰豐", source: source.caption.includes("鼎泰豐") ? "caption" : "ocr" },
                  branch: { value: "信義本店", quote: "信義本店", source: source.caption.includes("信義本店") ? "caption" : "ocr" },
                  address: { value: "信義路二段194號", quote: "信義路二段194號", source: source.caption.includes("信義路二段194號") ? "caption" : "ocr" },
                  transport: null,
                },
              ],
              nonPlaceMentions: [],
            };
          },
          search: fakeSearch,
        });
      },
    });
    return { output, observedProvenances };
  };

  // Case 1: User A shares public URL with NO client caption / NO client OCR -> verified_public_fetch -> populates L0
  const ownerA = createMemoryOwnerCache();
  const statsA: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  const runA = await runRecovery(ownerA, statsA, {
    sourceUrl: "https://www.instagram.com/reel/PUBLIC99/?igsh=trackerA",
  });
  assert.deepEqual(runA.observedProvenances, [
    { kind: "verified_public_fetch", verifiedSourceUrl: "https://instagram.com/reel/PUBLIC99" },
  ]);
  assert.equal(extractCalls, 1);
  assert.equal(statsA.saves, 1);

  // Case 2: User B shares same public URL with rawText equal to URL itself -> still verified_public_fetch -> L0 HIT!
  const ownerB = createMemoryOwnerCache();
  const statsB: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
  const runB = await runRecovery(ownerB, statsB, {
    sourceUrl: "https://www.instagram.com/reel/PUBLIC99/",
    rawText: "https://www.instagram.com/reel/PUBLIC99/",
  });
  assert.deepEqual(runB.observedProvenances, [
    { kind: "verified_public_fetch", verifiedSourceUrl: "https://instagram.com/reel/PUBLIC99" },
  ]);
  assert.equal(extractCalls, 1);
  assert.equal(statsB.l0PublicHits, 1);

  // Parameterized counterexample matrix: ALL private/mixed/unverified cases MUST produce owner_private and NEVER read or write L0
  const privateCases: Array<{
    name: string;
    input: Parameters<typeof runSourceSearchRecovery>[0];
    resolvedUrl?: string;
    status?: "resolved" | "blocked_login" | "expired" | "opaque_unresolved";
  }> = [
    {
      name: "client-supplied private caption alongside resolved public URL",
      input: {
        sourceUrl: "https://www.instagram.com/reel/PRIVATE_CAPTION_1/",
        semanticSourceText: "My private anniversary note 鼎泰豐 信義本店 信義路二段194號",
      },
      status: "resolved",
    },
    {
      name: "client-supplied caption when public page is blocked_login (Codex P1 exact repro)",
      input: {
        sourceUrl: "https://www.instagram.com/reel/PRIVATE_LOCKED_1/",
        semanticSourceText: "Private DM quote 鼎泰豐 信義本店 信義路二段194號",
      },
      status: "blocked_login",
    },
    {
      name: "client-supplied caption identical to public caption still stays owner_private",
      input: {
        sourceUrl: "https://www.instagram.com/reel/PUBLIC99/",
        semanticSourceText: publicCaption,
      },
      status: "resolved",
    },
    {
      name: "client-supplied OCR alongside resolved public URL (no client caption)",
      input: {
        sourceUrl: "https://www.instagram.com/reel/PUBLIC99/",
        ocrText: "Private screenshot OCR 鼎泰豐 信義本店 信義路二段194號",
      },
      status: "resolved",
    },
    {
      name: "client-supplied OCR when public fetch is opaque_unresolved",
      input: {
        sourceUrl: "https://www.instagram.com/reel/PRIVATE_OCR_1/",
        ocrText: "Private screenshot OCR 鼎泰豐 信義本店 信義路二段194號",
      },
      status: "opaque_unresolved",
    },
    {
      name: "allowlisted URL redirecting to non-allowlisted external host",
      input: {
        sourceUrl: "https://xhslink.com/a/redirect1",
      },
      resolvedUrl: "https://evil.example.com/private/post",
      status: "resolved",
    },
    {
      name: "non-allowlisted platform URL (dianping.com)",
      input: {
        sourceUrl: "https://www.dianping.com/shop/12345",
      },
      resolvedUrl: "https://www.dianping.com/shop/12345",
      status: "resolved",
    },
  ];

  // Spy on publicCache to guarantee ZERO reads and ZERO writes for every private/mixed case
  let publicReads = 0;
  let publicWrites = 0;
  const origLoad = publicCache.load.bind(publicCache);
  const origSave = publicCache.save.bind(publicCache);
  publicCache.load = async (...args) => {
    publicReads += 1;
    return origLoad(...args);
  };
  publicCache.save = async (...args) => {
    publicWrites += 1;
    return origSave(...args);
  };

  for (const tc of privateCases) {
    const owner = createMemoryOwnerCache();
    const stats: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
    const beforeExtracts: number = extractCalls;
    const run = await runRecovery(owner, stats, tc.input, {
      resolvedUrl: tc.resolvedUrl,
      status: tc.status,
    });
    assert.ok(run.observedProvenances.length >= 1, `${tc.name}: expected analyzer to run`);
    assert.deepEqual(
      run.observedProvenances,
      run.observedProvenances.map((): ExtractionCacheProvenance => ownerPrivate),
      `${tc.name}: must downgrade to owner_private`,
    );
    assert.equal(stats.l0PublicHits, 0, `${tc.name}: must never hit L0`);
    assert.equal(extractCalls, beforeExtracts + 1, `${tc.name}: must run fresh extraction instead of hitting L0`);
    assert.equal(owner.store.size, 1, `${tc.name}: must still save to owner-private cache`);
  }

  assert.equal(publicReads, 0, "private/mixed/unverified cases must never call publicCache.load");
  assert.equal(publicWrites, 0, "private/mixed/unverified cases must never call publicCache.save");
});

test("L0 PublicUrlExtractionCache boundary & property invariants: URLs, keys, payloads, LRU eviction, mutation isolation, and constructor guards", async () => {
  // Constructor guards against NaN/Infinity/negative options
  let clock = 1_700_000_000_000;
  const cache = new PublicUrlExtractionCache({
    ttlMs: Number.NaN,
    maxMemEntries: 16,
    now: () => clock,
  });

  const validUrl = "https://www.threads.net/@savvysave_/post/BOUNDARY1";
  const validKey = sha256("valid-key");

  // 1. Malformed / disallowed URLs and owner_private provenance never read or write
  const badProvenances: ExtractionCacheProvenance[] = [
    ownerPrivate,
    verifiedPublic(""),
    verifiedPublic("https://evil.example.com/reel/1"),
    verifiedPublic("http://instagram.com/reel/1"),
    verifiedPublic("https://127.0.0.1/p/1"),
    verifiedPublic("https://user:pass@instagram.com/reel/1"),
    verifiedPublic("https://instagram.com:8443/reel/1"),
    verifiedPublic(`https://instagram.com/reel/${"a".repeat(4100)}`),
  ];
  for (const prov of badProvenances) {
    await cache.save(prov, validKey, sampleVenueExtraction);
    assert.equal(await cache.load(prov, validKey), undefined);
  }

  // 2. Malformed inputKeys (not exact 64 lowercase hex) never read or write
  const badKeys = [
    "",
    "abc",
    "A".repeat(64), // uppercase rejected
    "a".repeat(63),
    "a".repeat(65),
    `${"a".repeat(63)}g`,
    "'; drop table public_url_extraction_cache; --",
  ];
  for (const badKey of badKeys) {
    await cache.save(verifiedPublic(validUrl), badKey, sampleVenueExtraction);
    assert.equal(await cache.load(verifiedPublic(validUrl), badKey), undefined);
  }

  // 3. Malformed / oversized extraction payloads rejected
  const oversized = { venues: [{ name: { value: "x".repeat(65_000), quote: "x", source: "caption" } }] };
  for (const badPayload of [null, undefined, 42, "not-json", "[]", "{}", { noVenues: true }, { venues: "not-array" }, oversized]) {
    const k = sha256(`bad-payload-${String(badPayload).slice(0, 20)}`);
    await cache.save(verifiedPublic(validUrl), k, badPayload);
    assert.equal(await cache.load(verifiedPublic(validUrl), k), undefined);
  }

  // 4. Caller mutation isolation: mutating input or returned object cannot poison cached entry
  const mutableInput = structuredClone(sampleVenueExtraction);
  await cache.save(verifiedPublic(validUrl), validKey, mutableInput);
  mutableInput.venues[0]!.name.value = "MUTATED_AFTER_SAVE";

  const firstLoad = (await cache.load(verifiedPublic(validUrl), validKey)) as typeof sampleVenueExtraction;
  assert.equal(firstLoad.venues[0]!.name.value, "鼎泰豐");
  firstLoad.venues[0]!.name.value = "MUTATED_AFTER_LOAD";

  const secondLoad = (await cache.load(verifiedPublic(validUrl), validKey)) as typeof sampleVenueExtraction;
  assert.equal(secondLoad.venues[0]!.name.value, "鼎泰豐");

  // 5. LRU eviction bound (maxMemEntries = 16): oldest unused key evicted, recently accessed key retained
  const lruCache = new PublicUrlExtractionCache({ maxMemEntries: 16, now: () => clock });
  const keys = Array.from({ length: 18 }, (_, i) => sha256(`lru-key-${i}`));
  for (let i = 0; i < 16; i += 1) {
    await lruCache.save(verifiedPublic(validUrl), keys[i]!, { venues: [{ id: i }] });
  }
  // Touch key 0 so it becomes MRU; key 1 is now LRU
  assert.deepEqual(await lruCache.load(verifiedPublic(validUrl), keys[0]!), { venues: [{ id: 0 }] });
  // Insert keys 16 and 17 -> should evict keys 1 and 2, keeping key 0
  await lruCache.save(verifiedPublic(validUrl), keys[16]!, { venues: [{ id: 16 }] });
  await lruCache.save(verifiedPublic(validUrl), keys[17]!, { venues: [{ id: 17 }] });
  assert.deepEqual(await lruCache.load(verifiedPublic(validUrl), keys[0]!), { venues: [{ id: 0 }] });
  assert.equal(await lruCache.load(verifiedPublic(validUrl), keys[1]!), undefined);
  assert.equal(await lruCache.load(verifiedPublic(validUrl), keys[2]!), undefined);
  assert.deepEqual(await lruCache.load(verifiedPublic(validUrl), keys[17]!), { venues: [{ id: 17 }] });
});

test("L0 PublicUrlExtractionCache DB behavior: 42P01 disables DB permanently, transient errors recover, and DB rows are validated", async () => {
  // 1. 42P01 (table missing) sets dbTableMissing and falls back to memory without re-querying DB
  let missingDbCalls = 0;
  const unmigratedPool = {
    query: async () => {
      missingDbCalls += 1;
      const err = new Error('relation "public_url_extraction_cache" does not exist') as Error & { code: string };
      err.code = "42P01";
      throw err;
    },
  };
  const missingCache = new PublicUrlExtractionCache({ pool: unmigratedPool });
  const key = sha256("prompt-1");
  const prov = verifiedPublic("https://www.threads.net/@savvysave_/post/ABC123");

  assert.equal(await missingCache.load(prov, key), undefined);
  await missingCache.save(prov, key, { venues: [{ name: "Test" }] });
  assert.deepEqual(await missingCache.load(prov, key), { venues: [{ name: "Test" }] });
  assert.equal(missingDbCalls, 1);

  // 2. Transient DB error does NOT permanently disable DB access
  let transientCalls = 0;
  const clock = 1_700_000_000_000;
  const flakyPool = {
    query: async () => {
      transientCalls += 1;
      if (transientCalls === 1) {
        const err = new Error("connection reset") as Error & { code: string };
        err.code = "57P01";
        throw err;
      }
      return {
        rows: [{ extracted: { venues: [{ name: "Recovered" }] }, expires_ms: clock + 60_000 }],
      };
    },
  };
  const transientCache = new PublicUrlExtractionCache({ pool: flakyPool, now: () => clock });
  assert.equal(await transientCache.load(prov, key), undefined);
  assert.deepEqual(await transientCache.load(prov, key), { venues: [{ name: "Recovered" }] });
  assert.equal(transientCalls, 2);

  // 3. Corrupted or already-expired DB row is rejected and never cached in memory
  const badRowPool = {
    query: async () => ({
      rows: [{ extracted: { corrupt: true }, expires_ms: clock + 60_000 }],
    }),
  };
  const badRowCache = new PublicUrlExtractionCache({ pool: badRowPool, now: () => clock });
  assert.equal(await badRowCache.load(prov, key), undefined);

  const expiredRowPool = {
    query: async () => ({
      rows: [{ extracted: { venues: [{ name: "Stale" }] }, expires_ms: clock - 1 }],
    }),
  };
  const expiredRowCache = new PublicUrlExtractionCache({ pool: expiredRowPool, now: () => clock });
  assert.equal(await expiredRowCache.load(prov, key), undefined);
});

test("server.ts wires composeLayeredExtractionCache exclusively through fail-closed provenance from runSourceSearchRecovery", () => {
  const serverSource = readFileSync(new URL("../src/server.ts", import.meta.url), "utf8");
  const calls = [...serverSource.matchAll(/composeLayeredExtractionCache\(\{[\s\S]*?\}\)/g)];
  assert.equal(calls.length, 2, "expected exactly 2 composeLayeredExtractionCache call sites in server.ts");
  for (const match of calls) {
    assert.match(match[0], /provenance:\s*context\?\.provenance\s*\?\?\s*\{\s*kind:\s*"owner_private"\s*\}/);
    assert.doesNotMatch(match[0], /\bsourceUrl\s*:/);
  }
  const shareHandler = serverSource.slice(
    serverSource.indexOf("async function handleShareExtension"),
    serverSource.indexOf("function requiredShareExtensionToken"),
  );
  assert.match(shareHandler, /preferPublicFetchBeforeClientCaption:\s*true/);
  assert.match(shareHandler, /includeMediaEvidence:\s*true/);
  assert.match(shareHandler, /mediaRecoveryPolicy:\s*"zero_verified_venues"/);
  assert.match(shareHandler, /mediaRecoveryTimeoutMs:\s*\d+/);
});

test("Share Extension L0 cache: repeated shares of a viral 6-place URL with different boilerplate titles hit L0 with 0 extra LLM and 0 extra Google Places calls", async () => {
  const sixVenues = [
    { name: "麵屋一燈", address: "台北市中山區南京東路一段29號", dish: "濃厚魚介沾麵", id: "ChIJ_itto_1", lat: 25.052, lng: 121.522 },
    { name: "隱家拉麵", address: "台北市士林區中山北路五段505巷1號", dish: "黃金雞湯拉麵", id: "ChIJ_kakurega_2", lat: 25.093, lng: 121.526 },
    { name: "勝王拉麵", address: "台北市中山區林森北路306號", dish: "薩索雞白湯拉麵", id: "ChIJ_katsuo_3", lat: 25.056, lng: 121.525 },
    { name: "柑橘Shinn", address: "台北市大安區仁愛路四段228-6號", dish: "柑橘鹽味拉麵", id: "ChIJ_shinn_4", lat: 25.037, lng: 121.551 },
    { name: "鬼金棒", address: "台北市中山區長安西路19巷2弄35號", dish: "辣麻味噌拉麵", id: "ChIJ_kikanbo_5", lat: 25.051, lng: 121.521 },
    { name: "鳥人拉麵", address: "台北市大安區復興南路一段107巷5弄9號", dish: "厚切叉燒雞白湯", id: "ChIJ_totto_6", lat: 25.043, lng: 121.545 },
  ];
  const publicCaption = sixVenues.map((v, i) => `${i + 1}. ${v.name}｜${v.address}｜必點：${v.dish}`).join("\n");
  const resolvedUrl = "https://www.instagram.com/reel/VIRAL6RAMEN/";
  const html = `<html><head><meta property="og:url" content="${resolvedUrl}"><meta property="og:description" content="${publicCaption}"></head></html>`;

  const publicCache = new PublicUrlExtractionCache({ ttlMs: 30 * 24 * 60 * 60 * 1000 });
  const placeStats: PlaceSearchWaterfallStats = {
    l1CatalogHits: 0,
    l1ChinaAmapHits: 0,
    l1BurstCacheHits: 0,
    l1InFlightCoalesced: 0,
    l3GooglePlacesCalls: 0,
  };
  let extractCalls = 0;
  let googlePlacesCalls = 0;
  const seenPrompts: string[] = [];

  const costOptimizedSearch = createCostOptimizedPlaceSearch({
    stats: placeStats,
    googleSearch: async (query) => {
      googlePlacesCalls += 1;
      const found = sixVenues.find(v => query.includes(v.name));
      return found
        ? [{ id: found.id, name: found.name, address: found.address, latitude: found.lat, longitude: found.lng }]
        : [];
    },
  });

  const shareVariants = [
    { url: "https://www.instagram.com/reel/VIRAL6RAMEN/?igsh=userA_token", caption: "Instagram" },
    { url: "https://instagram.com/reel/VIRAL6RAMEN?utm_source=ig_web_copy_link", caption: "Tokyo & Taipei 6 Ramen Spots | Instagram" },
    { url: "https://www.instagram.com/reel/VIRAL6RAMEN/?utm_medium=share_sheet", caption: "Check out @ramen_lover's reel on Instagram!" },
    { url: "https://instagram.com/reel/VIRAL6RAMEN/", caption: "台北必吃6間拉麵清單 🍜" },
    { url: "https://www.instagram.com/reel/VIRAL6RAMEN/?igsh=userE_xyz&utm_campaign=share", caption: "See this Instagram reel by @taipeifoodie" },
  ];

  for (let i = 0; i < shareVariants.length; i += 1) {
    const variant = shareVariants[i]!;
    const ownerCache = createMemoryOwnerCache();
    const cacheStats: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
    const observedProvenances: ExtractionCacheProvenance[] = [];

    const output = await runSourceSearchRecovery(
      { sourceUrl: variant.url, semanticSourceText: variant.caption },
      async () => html,
      async () => [],
      {
        includeMediaEvidence: false,
        preferPublicFetchBeforeClientCaption: true,
        sourceDocumentResolver: async (url) => ({
          html,
          resolution: {
            originalURL: url,
            resolvedURL: resolvedUrl,
            redirectChain: [url, resolvedUrl],
            status: "resolved",
            caption: publicCaption,
          },
        }),
        semanticAnalyzer: (source, context) => {
          const provenance = context?.provenance ?? ownerPrivate;
          observedProvenances.push(provenance);
          return analyzeSocialCaption(source, {
            cache: composeLayeredExtractionCache({
              ownerCache,
              publicCache,
              provenance,
              stats: cacheStats,
            }),
            extract: async (prompt) => {
              extractCalls += 1;
              seenPrompts.push(prompt);
              return {
                venues: sixVenues.map(v => ({
                  name: { value: v.name, quote: `${v.name}｜${v.address}｜必點：${v.dish}`, source: "caption" },
                  branch: null,
                  address: { value: v.address, quote: `${v.name}｜${v.address}｜必點：${v.dish}`, source: "caption" },
                  transport: null,
                  dishes: [{ value: v.dish, quote: `${v.name}｜${v.address}｜必點：${v.dish}`, source: "caption" }],
                })),
                nonPlaceMentions: sixVenues.map(v => ({
                  kind: "dish",
                  value: v.dish,
                  quote: `${v.name}｜${v.address}｜必點：${v.dish}`,
                  source: "caption",
                })),
              };
            },
            search: costOptimizedSearch,
          });
        },
      },
    );

    assert.equal(output.semanticStatus, "ready");
    assert.equal(output.candidates.length, 6, `share #${i + 1} should return all 6 verified venues`);
    assert.deepEqual(
      output.candidates.map(c => c.dishes),
      sixVenues.map(v => [v.dish]),
      `share #${i + 1} should preserve per-venue dishes from L0`,
    );
    assert.deepEqual(observedProvenances, [
      { kind: "verified_public_fetch", verifiedSourceUrl: "https://instagram.com/reel/VIRAL6RAMEN" },
    ]);
    if (i === 0) {
      assert.equal(cacheStats.misses, 1);
      assert.equal(cacheStats.saves, 1);
      assert.equal(cacheStats.l0PublicHits, 0);
    } else {
      assert.equal(cacheStats.l0PublicHits, 1, `share #${i + 1} must hit 30-day L0 cache`);
      assert.equal(cacheStats.misses, 0, `share #${i + 1} must not miss L0`);
    }
  }

  assert.equal(extractCalls, 1, "repeated shares of viral 6-place URL must incur 0 extra LLM calls");
  assert.equal(googlePlacesCalls, 6, "repeated shares of viral 6-place URL must incur 0 extra Google Places calls");
  assert.equal(placeStats.l1BurstCacheHits, 24, "all 4 repeat shares x 6 venues must hit L1 burst cache");
  assert.ok(seenPrompts.length === 1 && !seenPrompts[0]!.includes("Instagram"), "boilerplate share-sheet title must never enter L0 extraction prompt");
});

test("Share Extension public-first mode falls back to genuine client caption under owner_private when public fetch fails or yields zero venues, and keeps OCR strictly private", async () => {
  const publicCache = new PublicUrlExtractionCache();
  let publicReads = 0;
  let publicWrites = 0;
  const origLoad = publicCache.load.bind(publicCache);
  const origSave = publicCache.save.bind(publicCache);
  publicCache.load = async (...args) => { publicReads += 1; return origLoad(...args); };
  publicCache.save = async (...args) => { publicWrites += 1; return origSave(...args); };

  const privateCaption = "私藏清單：鼎泰豐 信義本店 信義路二段194號 必吃小籠包";

  // 1. Blocked login page -> falls back to client caption under owner_private (0 L0 reads/writes)
  const blockedProvenances: ExtractionCacheProvenance[] = [];
  const blockedResult = await runSourceSearchRecovery(
    { sourceUrl: "https://www.xiaohongshu.com/explore/locked123", semanticSourceText: privateCaption },
    async () => "<html><title>Login</title></html>",
    async () => [],
    {
      includeMediaEvidence: false,
      preferPublicFetchBeforeClientCaption: true,
      sourceDocumentResolver: async (url) => ({
        html: "<html><title>Login</title></html>",
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "blocked_login" },
      }),
      semanticAnalyzer: (source, context) => {
        const prov = context?.provenance ?? ownerPrivate;
        blockedProvenances.push(prov);
        return analyzeSocialCaption(source, {
          cache: composeLayeredExtractionCache({ ownerCache: createMemoryOwnerCache(), publicCache, provenance: prov }),
          extract: async () => sampleVenueExtraction,
          search: fakeSearch,
        });
      },
    },
  );
  assert.equal(blockedResult.semanticStatus, "ready");
  assert.equal(blockedResult.candidates.length, 1);
  assert.deepEqual(blockedProvenances, [ownerPrivate]);
  assert.equal(publicReads, 0);
  assert.equal(publicWrites, 0);

  // 2. Public page resolves with teaser-only text yielding no_place_evidence -> Stage 2 uses client caption under owner_private
  const teaserHtml = '<html><head><meta property="og:description" content="Check out this delicious lunch!"></head></html>';
  const teaserProvenances: ExtractionCacheProvenance[] = [];
  let teaserCalls = 0;
  const teaserResult = await runSourceSearchRecovery(
    { sourceUrl: "https://www.instagram.com/reel/TEASER_ONLY/", semanticSourceText: privateCaption },
    async () => teaserHtml,
    async () => [],
    {
      includeMediaEvidence: false,
      preferPublicFetchBeforeClientCaption: true,
      sourceDocumentResolver: async (url) => ({
        html: teaserHtml,
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved", caption: "Check out this delicious lunch!" },
      }),
      semanticAnalyzer: (source, context) => {
        const prov = context?.provenance ?? ownerPrivate;
        teaserProvenances.push(prov);
        teaserCalls += 1;
        return analyzeSocialCaption(source, {
          cache: composeLayeredExtractionCache({ ownerCache: createMemoryOwnerCache(), publicCache, provenance: prov }),
          extract: async () => (source.caption.includes("鼎泰豐") ? sampleVenueExtraction : { venues: [], nonPlaceMentions: [] }),
          search: fakeSearch,
        });
      },
    },
  );
  assert.equal(teaserResult.semanticStatus, "ready");
  assert.equal(teaserResult.candidates[0]?.placeId, "ChIJ_dtf");
  assert.equal(teaserCalls, 2);
  assert.deepEqual(teaserProvenances, [
    { kind: "verified_public_fetch", verifiedSourceUrl: "https://instagram.com/reel/TEASER_ONLY" },
    ownerPrivate,
  ]);
  // Stage 2 (owner_private) never wrote private caption to L0; Stage 1 only wrote empty-venues public extraction
  const writesBeforeOcr = publicWrites;
  const readsBeforeOcr = publicReads;

  // 3. Client OCR present alongside resolved public URL -> strictly owner_private (0 L0 reads/writes)
  const ocrProvenances: ExtractionCacheProvenance[] = [];
  const publicHtml = '<html><head><meta property="og:description" content="台北必吃 鼎泰豐 信義本店 信義路二段194號"></head></html>';
  await runSourceSearchRecovery(
    {
      sourceUrl: "https://www.instagram.com/reel/OCR_PRIVATE_TEST/",
      semanticSourceText: "Instagram",
      ocrText: "私密截圖 鼎泰豐 信義本店 信義路二段194號",
    },
    async () => publicHtml,
    async () => [],
    {
      includeMediaEvidence: false,
      preferPublicFetchBeforeClientCaption: true,
      sourceDocumentResolver: async (url) => ({
        html: publicHtml,
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" },
      }),
      semanticAnalyzer: (source, context) => {
        const prov = context?.provenance ?? ownerPrivate;
        ocrProvenances.push(prov);
        return analyzeSocialCaption(source, {
          cache: composeLayeredExtractionCache({ ownerCache: createMemoryOwnerCache(), publicCache, provenance: prov }),
          extract: async () => sampleVenueExtraction,
          search: fakeSearch,
        });
      },
    },
  );
  assert.deepEqual(ocrProvenances, [ownerPrivate]);
  assert.equal(publicReads, readsBeforeOcr, "client OCR must never read L0");
  assert.equal(publicWrites, writesBeforeOcr, "client OCR must never write L0");
});

test("Property test: canonical viral social URLs across platforms hit L0 regardless of boilerplate titles and tracking params", async () => {
  const platforms = [
    {
      canonical: "https://instagram.com/reel/PROP1",
      variants: [
        "https://www.instagram.com/reel/PROP1/?igsh=aaa",
        "https://instagram.com/reel/PROP1?utm_source=ig_share&utm_medium=copy",
      ],
    },
    {
      canonical: "https://threads.net/@savvy/post/PROP2",
      variants: [
        "https://www.threads.net/@savvy/post/PROP2?xmt=abc",
        "https://threads.net/@savvy/post/PROP2/?utm_source=threads",
      ],
    },
    {
      canonical: "https://tiktok.com/@chef/video/7650052642089225493",
      variants: [
        "https://www.tiktok.com/@chef/video/7650052642089225493?_r=1&_t=abc",
        "https://tiktok.com/@chef/video/7650052642089225493/?sender_device=mobile&utm_source=copy",
      ],
    },
    {
      canonical: "https://x.com/foodie/status/1900000001",
      variants: [
        "https://twitter.com/foodie/status/1900000001?s=20&t=xyz",
        "https://x.com/foodie/status/1900000001?utm_medium=social",
      ],
    },
  ];
  const publicCaption = "台北必吃 鼎泰豐 信義本店 信義路二段194號";
  const publicCache = new PublicUrlExtractionCache();

  for (const platform of platforms) {
    let extracts = 0;
    let googleCalls = 0;
    const search = createCostOptimizedPlaceSearch({
      googleSearch: async () => {
        googleCalls += 1;
        return fakeSearch();
      },
    });
    const html = `<html><head><meta property="og:description" content="${publicCaption}"></head></html>`;

    for (let idx = 0; idx < platform.variants.length; idx += 1) {
      const stats: LayeredExtractionCacheStats = { ownerHits: 0, l0PublicHits: 0, misses: 0, saves: 0 };
      const output = await runSourceSearchRecovery(
        { sourceUrl: platform.variants[idx]!, semanticSourceText: `Boilerplate Share Title #${idx}` },
        async () => html,
        async () => [],
        {
          includeMediaEvidence: false,
          preferPublicFetchBeforeClientCaption: true,
          sourceDocumentResolver: async (url) => ({
            html,
            resolution: { originalURL: url, resolvedURL: platform.canonical, redirectChain: [url, platform.canonical], status: "resolved" },
          }),
          semanticAnalyzer: (source, context) => analyzeSocialCaption(source, {
            cache: composeLayeredExtractionCache({
              ownerCache: createMemoryOwnerCache(),
              publicCache,
              provenance: context?.provenance ?? ownerPrivate,
              stats,
            }),
            extract: async () => {
              extracts += 1;
              return sampleVenueExtraction;
            },
            search,
          }),
        },
      );
      assert.equal(output.semanticStatus, "ready");
      if (idx > 0) assert.equal(stats.l0PublicHits, 1, `${platform.canonical} repeat share must hit L0`);
    }
    assert.equal(extracts, 1, `${platform.canonical} should run LLM exactly once`);
    assert.equal(googleCalls, 1, `${platform.canonical} should run Google Places exactly once`);
  }
});
