import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import {
  PublicUrlExtractionCache,
  composeLayeredExtractionCache,
  type LayeredExtractionCacheStats,
} from "./publicUrlExtractionCache.js";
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

  // User B shares same public reel with different tracking params -> L0 HIT (0 extra LLM calls!)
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
  assert.equal(extractCalls, 1);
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
  const layeredD = composeLayeredExtractionCache({ ownerCache: ownerD, publicCache, sourceUrl: viralUrlUserB });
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
  assert.equal(dbCalls, 1);
});
