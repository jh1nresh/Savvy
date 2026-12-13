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
});
