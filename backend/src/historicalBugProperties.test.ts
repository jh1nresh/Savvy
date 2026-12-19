import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  ASSISTANT_MAX_GROUNDING_PLACES,
  extractGroundingPlacesFromGeminiResponse,
  isInsideMainlandChinaAssistantCoords,
  looksLikeJsonEnvelope,
  normalizeAssistantQueryRequest,
  parseGeminiCandidateResponse,
  resolveAssistantGeminiModels,
  resolveAssistantGroundingConfig,
  sanitizeAssistantModelOutput,
  stripAssistantMarkdownNoise,
} from "./assistantQuery.js";
import {
  DailyAIQuotaStore,
  DailyAIQuotaUnavailableError,
  FREE_DAILY_AI_LIMIT,
  type DailyAIQuotaQueryable,
} from "./aiQuota.js";
import { isInsideMainlandChinaTerritory } from "./chinaTerritory.js";
import {
  GOOGLE_MAPS_LIST_MAX_ENTRIES,
  GoogleMapsListInputError,
  GoogleMapsListUnreadableError,
  extractGoogleMapsListId,
  parseGoogleMapsEntityListPayload,
  parseTrustedGoogleMapsUrl,
} from "./googleMapsListImport.js";
import {
  isGooglePlacesPhotoURL,
  sanitizePlacePatchBody,
  sanitizePlacePostBody,
} from "./googlePlacesPhotoWrite.js";
import { DuplicateGooglePlaceError, resolveExistingUserGooglePlace } from "./placeGoogleDedup.js";
import {
  SCREENSHOT_CAPTURE_MAX_IMAGE_BYTES,
  SCREENSHOT_CAPTURE_MAX_PLACES,
  ScreenshotCaptureInputError,
  normalizeScreenshotCaptureRequest,
  sanitizeScreenshotPromptPlan,
} from "./screenshotPrompt.js";
import {
  normalizeAmapPhotoUrls,
  normalizeChinaPlaceResolveRequest,
  resolveChinaPlace,
} from "./chinaPlaceResolver.js";
import { AnalysisControlError } from "./analysisUsage.js";
import {
  CLIP_LIST_NEARBY_DUPLICATE_METERS,
  FREE_LIST_SAVE_LIMIT,
  clipListPlaceIdentities,
  clipListPlacesAreNearbyDuplicate,
  clipListSavedIdentity,
  mergeClipListPlace,
  planClipListSave,
  promoteGooglePlaceId,
  uniqueClipListItems,
} from "./clipListSave.js";
import { listDatabasePublicDiscoveryPosts, upsertEditorialDiscoveryBatch } from "./editorialDiscoveryStore.js";
import {
  normalizeGoogleMapsUrl,
  resolveMapsUrlsWithMapsTools,
} from "./mapsExperienceTools.js";
import {
  executePlacePhotoProxy,
  executePlacePhotoResolve,
  isInsideMainlandChinaCoords,
  normalizeMapSafePublicHttpsUrl,
  normalizeWikimediaThumbnailUrl,
} from "./placePhotoProxy.js";
import {
  PublicDiscoveryError,
  gcj02ToWgs84,
  isInsideMainlandChinaBoundary,
  servePublicDiscoveryIndex,
  validatePublicDiscoveryManifest,
  type PublicDiscoveryIndex,
} from "./publicDiscovery.js";
import {
  consolidatedSavedPlaceGroups,
  decideSavedPlaceInsert,
  freeSavedPlaceLimit,
  savedPlacesMatch,
  updateSavedPlaceWithinLimit,
  type SavedPlaceIdentity,
} from "./savedPlaceLimit.js";

function mulberry32(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state |= 0;
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function forwardWgs84ToGcj02(lat: number, lon: number): { latitude: number; longitude: number } {
  const a = 6_378_245.0;
  const ee = 0.00669342162296594323;
  const x = lon - 105.0;
  const y = lat - 35.0;
  let dLat = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
  dLat += ((20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0) / 3.0;
  dLat += ((20.0 * Math.sin(y * Math.PI) + 40.0 * Math.sin((y / 3.0) * Math.PI)) * 2.0) / 3.0;
  dLat += ((160.0 * Math.sin((y / 12.0) * Math.PI) + 320.0 * Math.sin((y * Math.PI) / 30.0)) * 2.0) / 3.0;
  let dLon = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
  dLon += ((20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0) / 3.0;
  dLon += ((20.0 * Math.sin(x * Math.PI) + 40.0 * Math.sin((x / 3.0) * Math.PI)) * 2.0) / 3.0;
  dLon += ((150.0 * Math.sin((x / 12.0) * Math.PI) + 300.0 * Math.sin((x / 30.0) * Math.PI)) * 2.0) / 3.0;
  const radLat = (lat / 180.0) * Math.PI;
  const sinLat = Math.sin(radLat);
  const magic = 1.0 - ee * sinLat * sinLat;
  const sqrtMagic = Math.sqrt(magic);
  return {
    latitude: lat + (dLat * 180.0) / (((a * (1.0 - ee)) / (magic * sqrtMagic)) * Math.PI),
    longitude: lon + (dLon * 180.0) / ((a / sqrtMagic) * Math.cos(radLat) * Math.PI),
  };
}

function hasLoneSurrogate(value: string): boolean {
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = i + 1 < value.length ? value.charCodeAt(i + 1) : 0;
      if (next < 0xdc00 || next > 0xdfff) return true;
      i += 1;
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      return true;
    }
  }
  return false;
}

// ============================================================================
// 1. Mainland China Coordinates & GCJ-02 <-> WGS-84 Datum Invariants
// ============================================================================

test("property: China coord classifiers reject NaN/Infinity and preserve Taiwan/HK/Macau/KR/JP exclusions across 250 trials", () => {
  const nonFinitePairs: Array<[number, number]> = [
    [Number.NaN, Number.NaN],
    [31.23, Number.NaN],
    [Number.NaN, 121.47],
    [Number.POSITIVE_INFINITY, 121.47],
    [31.23, Number.NEGATIVE_INFINITY],
    [-91, 121.47],
    [31.23, 181],
  ];
  for (const [lat, lon] of nonFinitePairs) {
    assert.equal(isInsideMainlandChinaCoords(lat, lon), false, `isInsideMainlandChinaCoords(${lat}, ${lon}) must be false`);
    assert.equal(
      isInsideMainlandChinaAssistantCoords(lat, lon),
      false,
      `isInsideMainlandChinaAssistantCoords(${lat}, ${lon}) must be false`,
    );
    const inv = gcj02ToWgs84(lat, lon);
    assert.ok(Object.is(inv.latitude, lat) && Object.is(inv.longitude, lon), "gcj02ToWgs84 must be identity on non-finite/outside coords");
  }

  const rng = mulberry32(202612041);
  // 250 random Mainland interior points: round-trip gcj02ToWgs84(wgs84ToGcj02(p)) within 1e-6 deg (< 0.12m).
  for (let i = 0; i < 250; i += 1) {
    const lat = 26.5 + rng() * 14.0; // 26.5 .. 40.5 (Guizhou/Hunan/Shanghai/Beijing interior)
    const lon = 100.0 + rng() * 21.5; // 100.0 .. 121.5
    assert.equal(isInsideMainlandChinaCoords(lat, lon), true);
    assert.equal(isInsideMainlandChinaAssistantCoords(lat, lon), true);
    const gcj = forwardWgs84ToGcj02(lat, lon);
    const back = gcj02ToWgs84(gcj.latitude, gcj.longitude);
    assert.ok(Math.abs(back.latitude - lat) < 1e-6, `lat round-trip drift too large at trial ${i}`);
    assert.ok(Math.abs(back.longitude - lon) < 1e-6, `lon round-trip drift too large at trial ${i}`);
  }

  // Non-Mainland East Asian exclusion regions must NEVER be classified as Mainland China in assistant routing.
  const excludedRegions = [
    { name: "Taiwan", minLat: 22.0, maxLat: 25.2, minLon: 120.0, maxLon: 122.0 },
    { name: "Hong Kong", minLat: 22.18, maxLat: 22.44, minLon: 113.86, maxLon: 114.35 },
    { name: "Macau", minLat: 22.11, maxLat: 22.21, minLon: 113.53, maxLon: 113.59 },
    { name: "South Korea", minLat: 33.2, maxLat: 38.5, minLon: 126.0, maxLon: 129.5 },
    { name: "Western Japan", minLat: 31.0, maxLat: 35.5, minLon: 129.8, maxLon: 135.0 },
    { name: "Okinawa", minLat: 24.3, maxLat: 28.5, minLon: 124.0, maxLon: 130.0 },
  ];
  for (let i = 0; i < 250; i += 1) {
    const region = excludedRegions[i % excludedRegions.length]!;
    const lat = region.minLat + rng() * (region.maxLat - region.minLat);
    const lon = region.minLon + rng() * (region.maxLon - region.minLon);
    assert.equal(
      isInsideMainlandChinaAssistantCoords(lat, lon),
      false,
      `${region.name} (${lat.toFixed(4)}, ${lon.toFixed(4)}) must not be classified as Mainland China`,
    );
  }
});

// ============================================================================
// 2. chinaPlaceResolver Counterexamples (blank halves, redirects, OOM, SSRF, AnalysisControlError)
// ============================================================================

test("property: chinaPlaceResolver rejects blank/invalid coords, 3xx redirects, oversized chunked bodies, bad photo URLs, and propagates AnalysisControlError", async () => {
  const rng = mulberry32(202612042);

  // Blank coordinate halves must NEVER coerce to 0 (Equator / Prime Meridian).
  const badLocations = [
    "121.47,",
    ",31.23",
    ",",
    " , ",
    "0,0",
    "181,31.23",
    "121.47,91",
    "NaN,31.23",
    "121.47,Infinity",
    "121.47,31.23,10",
    "",
  ];
  const req = normalizeChinaPlaceResolveRequest({ query: "蘭心餐廳", provider: "china" });
  const badLocResult = await resolveChinaPlace(req, {
    usageAuthorized: true,
    domesticApiKey: "amap-key",
    fetcher: async () =>
      Response.json({
        status: "1",
        pois: badLocations.map((location, idx) => ({
          id: `B000BAD${idx}`,
          name: `BadLoc ${idx}`,
          address: "Shanghai",
          location,
        })),
      }),
  });
  assert.equal(badLocResult.matches.length, 0, "blank/invalid/Null-Island POI locations must all be dropped");

  // 3xx redirect MUST be rejected with redirect: "manual" and body cancelled.
  let redirectCancelled = false;
  let sawManualRedirect = false;
  const redirectResult = await resolveChinaPlace(req, {
    usageAuthorized: true,
    domesticApiKey: "amap-key",
    fetcher: async (_input, init) => {
      sawManualRedirect = init?.redirect === "manual";
      const stream = new ReadableStream({
        start(controller) {
          controller.enqueue(new TextEncoder().encode("redirect body"));
        },
        cancel() {
          redirectCancelled = true;
        },
      });
      return new Response(stream, { status: 302, headers: { location: "https://evil.example/?leak=1" } });
    },
  });
  assert.equal(sawManualRedirect, true, "chinaPlaceResolver must pass redirect: 'manual'");
  assert.equal(redirectCancelled, true, "chinaPlaceResolver must cancel 3xx redirect body");
  assert.equal(redirectResult.matches.length, 0);

  // Oversized chunked response (no content-length header) MUST stop reading and cancel the stream.
  let oversizeCancelled = false;
  let chunksPulled = 0;
  const oversizeResult = await resolveChinaPlace(req, {
    usageAuthorized: true,
    domesticApiKey: "amap-key",
    maxResponseBytes: 4096,
    fetcher: async () => {
      const stream = new ReadableStream({
        pull(controller) {
          chunksPulled += 1;
          controller.enqueue(new Uint8Array(2048).fill(65));
        },
        cancel() {
          oversizeCancelled = true;
        },
      });
      return new Response(stream, { status: 200, headers: { "content-type": "application/json" } });
    },
  });
  assert.equal(oversizeResult.matches.length, 0);
  assert.equal(oversizeCancelled, true, "oversized chunked stream must be cancelled");
  assert.ok(chunksPulled <= 4, `stream must stop early on overflow, pulled=${chunksPulled}`);

  // AnalysisControlError MUST propagate instead of returning [].
  await assert.rejects(
    () =>
      resolveChinaPlace(req, {
        usageAuthorized: true,
        domesticApiKey: "amap-key",
        fetcher: async () => {
          throw new AnalysisControlError(429, "quota_exceeded", "Daily limit");
        },
      }),
    (err: unknown) => err instanceof AnalysisControlError && err.code === "quota_exceeded",
  );

  // 250 adversarial trials for normalizeAmapPhotoUrls.
  const badPhotoUrls = [
    "javascript:alert(1)",
    "http://evil.example/store.is.autonavi.com/a.jpg",
    "https://user:pass@store.is.autonavi.com/a.jpg",
    "https://store.is.autonavi.com:8443/a.jpg",
    "https://169.254.169.254/latest/meta-data",
    "https://store.is.autonavi.com.evil.com/a.jpg",
    "ftp://aos-comment.amap.com/a.jpg",
  ];
  const goodPhotoUrls = [
    "http://store.is.autonavi.com/showpic/abc",
    "https://aos-comment.amap.com/p/1.jpg",
    "https://aos-cdn-image.amap.com/p/2.jpg",
    "https://img.amap.com/p/3.jpg",
  ];
  for (let trial = 0; trial < 250; trial += 1) {
    const raw = Array.from({ length: 12 }, (_, idx) => {
      if (rng() < 0.5) return { url: badPhotoUrls[(trial + idx) % badPhotoUrls.length] };
      return { url: `${goodPhotoUrls[(trial + idx) % goodPhotoUrls.length]}?id=${trial}_${idx}` };
    });
    const out = normalizeAmapPhotoUrls(raw);
    assert.ok(out.length <= 6);
    assert.equal(new Set(out).size, out.length, "AMap photo URLs must be deduplicated");
    for (const href of out) {
      const parsed = new URL(href);
      assert.equal(parsed.protocol, "https:");
      assert.equal(parsed.username, "");
      assert.equal(parsed.password, "");
      assert.equal(parsed.port, "");
      assert.ok(parsed.hostname.endsWith(".autonavi.com") || parsed.hostname.endsWith(".amap.com"));
    }
  }
});

// ============================================================================
// 3. clipListSave: 200-Trial Brute-Force Oracle Parity + Null-Island Counterexample
// ============================================================================

function bruteForceUniqueClipListItems(items: unknown[]): Record<string, unknown>[] {
  let unique: Record<string, unknown>[] = [];
  for (const raw of items) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) continue;
    const obj = raw as Record<string, unknown>;
    const keys = new Set(clipListPlaceIdentities(obj));
    if (keys.size === 0) continue;
    const matched: number[] = [];
    for (let i = 0; i < unique.length; i += 1) {
      const existing = unique[i]!;
      const keyHit = clipListPlaceIdentities(existing).some((k) => keys.has(k));
      if (keyHit || clipListPlacesAreNearbyDuplicate(existing, obj)) {
        matched.push(i);
      }
    }
    if (matched.length === 0) {
      unique.push(promoteGooglePlaceId({ ...obj }));
      continue;
    }
    const keep = matched[0]!;
    let merged = mergeClipListPlace(unique[keep]!, obj);
    for (const other of matched.slice(1)) {
      merged = mergeClipListPlace(merged, unique[other]!);
    }
    unique[keep] = merged;
    if (matched.length > 1) {
      const remove = new Set(matched.slice(1));
      unique = unique.filter((_, idx) => !remove.has(idx));
    }
  }
  return unique;
}

test("property: clipListSave Null-Island non-collision + 200-trial exact parity with O(N^2) oracle + 100-cap boundary", () => {
  // Counterexample lock: two same-name places with null or empty coords MUST NOT collide at Null Island (0, 0).
  const nullTaipei = { id: "id-tpe", name: "Starbucks", latitude: null, longitude: null };
  const nullTokyo = { id: "id-tyo", name: "Starbucks", latitude: "", longitude: "" };
  assert.equal(clipListPlacesAreNearbyDuplicate(nullTaipei, nullTokyo), false);
  assert.ok(!clipListPlaceIdentities(nullTaipei).some((k) => k.startsWith("n:")));
  assert.ok(!clipListPlaceIdentities(nullTokyo).some((k) => k.startsWith("n:")));
  assert.equal(uniqueClipListItems([nullTaipei, nullTokyo]).length, 2);
  const nullIdentity = clipListSavedIdentity(nullTaipei);
  assert.equal(nullIdentity.latitude, undefined, "null latitude must not become 0");
  assert.equal(nullIdentity.longitude, undefined, "null longitude must not become 0");

  // 50-cap exact boundary checks.
  assert.equal(FREE_LIST_SAVE_LIMIT, 50);
  const oneNovel = [{ id: "new-1", name: "Novel Spot", latitude: 25.033, longitude: 121.565 }];
  assert.equal(
    planClipListSave({ items: oneNovel, existingIdentities: [], savedPlaceCount: 49 }).newlySaved,
    1,
  );
  const atCap = planClipListSave({ items: oneNovel, existingIdentities: [], savedPlaceCount: 50 });
  assert.equal(atCap.newlySaved, 0);
  assert.equal(atCap.overCap, 1);
  assert.equal(
    planClipListSave({ items: oneNovel, existingIdentities: [], savedPlaceCount: undefined }).newlySaved,
    1,
    "Pro/unknown tier (undefined count) must remain unlimited",
  );

  // 200 randomized trials proving indexed O(N) uniqueClipListItems matches O(N^2) brute-force oracle identically.
  const rng = mulberry32(202612043);
  const names = ["Onibus Coffee", "Katsu Midori", "Din Tai Fung", "Simple Kaffa", "Fuhang Soy Milk", "Starbucks"];
  for (let trial = 0; trial < 200; trial += 1) {
    const count = 5 + Math.floor(rng() * 25);
    const idPool = Array.from({ length: 8 }, (_, i) => (i % 2 === 0 ? `ChIJ_pool_${i}` : `id-${i}`));
    const items = Array.from({ length: count }, (_, idx) => {
      const name = names[Math.floor(rng() * names.length)]!;
      const hasCoords = rng() < 0.75;
      const baseLat = 25.033 + (Math.floor(rng() * 3) * 0.0004); // ~44m spacing so some are <120m and some >120m
      const baseLng = 121.565 + (Math.floor(rng() * 3) * 0.0012);
      const item: Record<string, unknown> = {
        name,
        ...(rng() < 0.6 ? { id: rng() < 0.4 ? idPool[Math.floor(rng() * idPool.length)] : `u-${trial}-${idx}` } : {}),
        ...(rng() < 0.3 ? { provider_place_id: idPool[Math.floor(rng() * idPool.length)] } : {}),
        ...(rng() < 0.25 ? { google_place_id: idPool[Math.floor(rng() * idPool.length)] } : {}),
        latitude: hasCoords ? baseLat : (rng() < 0.5 ? null : undefined),
        longitude: hasCoords ? baseLng : (rng() < 0.5 ? "" : undefined),
      };
      return item;
    });

    const fastUnique = uniqueClipListItems(items);
    const oracleUnique = bruteForceUniqueClipListItems(items);
    assert.deepEqual(fastUnique, oracleUnique, `uniqueClipListItems diverged from O(N^2) oracle on trial ${trial}`);

    // Verify planClipListSave invariants: newlySaved + alreadySaved + overCap === countable inputs.
    const existingPlaces = items.slice(0, Math.floor(count / 3));
    const existingIdentities = existingPlaces.flatMap((row) => clipListPlaceIdentities(row));
    const plan = planClipListSave({
      items,
      existingIdentities,
      existingPlaces,
      savedPlaceCount: FREE_LIST_SAVE_LIMIT - 5,
    });
    const countable = items.filter((row) => clipListPlaceIdentities(row).length > 0).length;
    assert.equal(plan.newlySaved + plan.alreadySaved + plan.overCap, countable);
    assert.ok(plan.newlySaved <= 5);
    assert.equal(plan.remaining, Math.max(0, 5 - plan.newlySaved));
    assert.ok(CLIP_LIST_NEARBY_DUPLICATE_METERS === 120);
  }
});

// ============================================================================
// 4. publicDiscovery & editorialDiscoveryStore 200-Trial Property Suite
// ============================================================================

test("property: publicDiscovery pagination, antimeridian bbox, GCJ02 projection, and empty 200 DB discovery hold across 200 trials", async () => {
  const rng = mulberry32(202612044);
  const now = new Date("2026-12-04T12:00:00.000Z");

  // 42P01 and empty DB rows must return 200-shape empty response (never 503), and reject non-null cursor with 400.
  const emptyUrl = new URL("https://api.example/v0/discovery/posts?bbox=121.4,24.9,121.7,25.2&limit=20");
  const missingTableRes = await listDatabasePublicDiscoveryPosts(
    {
      query: async () => {
        const err = new Error("relation does not exist") as Error & { code: string };
        err.code = "42P01";
        throw err;
      },
    },
    emptyUrl,
    { now },
  );
  assert.deepEqual(missingTableRes.posts, []);
  assert.equal(missingTableRes.nextCursor, null);
  await assert.rejects(
    () =>
      listDatabasePublicDiscoveryPosts(
        { query: async () => ({ rows: [] }) },
        new URL(`https://api.example/v0/discovery/posts?bbox=121.4,24.9,121.7,25.2&cursor=${"a".repeat(43)}`),
        { now },
      ),
    (err: unknown) => err instanceof PublicDiscoveryError && err.statusCode === 400,
  );

  // Build an index containing Mainland GCJ02, Taipei WGS84, and Antimeridian (+/-179) posts.
  const rawPosts = [
    ...Array.from({ length: 40 }, (_, i) => ({
      id: `threads:post_${i}`,
      platform: "threads" as const,
      sourceURL: `https://www.threads.com/@savvy/post/post_${i}`,
      authorName: "Savvy",
      authorHandle: "@savvy",
      title: `Post ${i}`,
      publishedAt: "2026-12-04T08:00:00.000Z",
      verifiedAt: `2026-12-04T10:${String(i % 60).padStart(2, "0")}:00.000Z`,
      visibility: "public" as const,
      locationEvidence: "reviewed_match" as const,
      cover: null,
      place:
        i < 15
          ? {
              provider: "amap" as const,
              providerPlaceID: `B000SH${i}`,
              name: `Shanghai ${i}`,
              address: `Shanghai Rd ${i}`,
              latitude: 31.23 + i * 0.002,
              longitude: 121.47 + i * 0.002,
              coordinateSystem: "GCJ02" as const,
              category: "food",
            }
          : i < 30
            ? {
                provider: "google_places" as const,
                providerPlaceID: `ChIJ_tpe_${i}`,
                name: `Taipei ${i}`,
                address: `Taipei Rd ${i}`,
                latitude: 25.03 + (i - 15) * 0.002,
                longitude: 121.56 + (i - 15) * 0.002,
                coordinateSystem: "WGS84" as const,
                category: "cafe",
              }
            : {
                provider: "google_places" as const,
                providerPlaceID: `ChIJ_fiji_${i}`,
                name: `Dateline ${i}`,
                address: `Fiji ${i}`,
                latitude: -17.8 + (i - 30) * 0.05,
                longitude: i % 2 === 0 ? 179.2 : -179.2,
                coordinateSystem: "WGS84" as const,
                category: "attraction",
              },
    })),
  ];

  const manifest: PublicDiscoveryIndex = validatePublicDiscoveryManifest(
    {
      schemaVersion: 1,
      generatedAt: "2026-12-04T11:00:00.000Z",
      expiresAt: "2026-12-05T11:00:00.000Z",
      coverage: [
        { platform: "instagram", status: "not_connected" },
        { platform: "threads", status: "connected" },
        { platform: "xiaohongshu", status: "not_connected" },
      ],
      posts: rawPosts,
    },
    now,
  );

  // Antimeridian bbox must return all 10 dateline posts across +179.2 and -179.2 and 0 Taipei/Shanghai posts.
  const datelineRes = servePublicDiscoveryIndex(
    manifest,
    new URL("https://api.example/v0/discovery/posts?bbox=178.0,-20.0,-178.0,-16.0&limit=50"),
    now,
    { googleVenues: true, multiVenue: true },
  );
  assert.equal(datelineRes.posts.length, 10);
  assert.ok(datelineRes.posts.every((p) => Math.abs(p.place.longitude) > 178));

  // 200 randomized pagination & revision-invariance trials across varied bboxes & page sizes.
  const bboxes = [
    "120.0,24.0,123.0,33.0",
    "178.0,-20.0,-178.0,-16.0",
    "-180.0,-90.0,180.0,90.0",
    "121.0,31.0,122.0,32.0",
  ];
  for (let trial = 0; trial < 200; trial += 1) {
    const bbox = bboxes[trial % bboxes.length]!;
    const limit = 1 + Math.floor(rng() * 12);
    const googleVenues = rng() < 0.7;
    const multiVenue = rng() < 0.5;
    const seenIds: string[] = [];
    let cursor: string | null = null;
    let firstRevision: string | undefined;
    let safety = 0;
    do {
      const qs = `bbox=${bbox}&limit=${limit}${cursor ? `&cursor=${cursor}` : ""}`;
      const page = servePublicDiscoveryIndex(
        manifest,
        new URL(`https://api.example/v0/discovery/posts?${qs}`),
        now,
        { googleVenues, multiVenue },
      );
      if (firstRevision === undefined) firstRevision = page.indexRevision;
      else assert.equal(page.indexRevision, firstRevision, "indexRevision must remain invariant across pages");
      assert.ok(page.posts.length <= limit);
      for (const p of page.posts) seenIds.push(`${p.id}:${p.place.providerPlaceID}`);
      cursor = page.nextCursor;
      safety += 1;
      assert.ok(safety <= 60, "pagination loop must terminate");
    } while (cursor !== null);
    assert.equal(new Set(seenIds).size, seenIds.length, "paginated cursor walk must never duplicate rows");
  }
});

// ============================================================================
// 5. placePhotoProxy: Surrogate-Safe Clamping, Redirect Key Stripping, Body Cancel, Deadline Budget
// ============================================================================

test("property: placePhotoProxy enforces surrogate-safe queries, case-insensitive key stripping, redirect cancellation, and bounded AMap deadline", async () => {
  const rng = mulberry32(202612045);

  // 200 trials with astral emoji/CJK strings at boundary index 79..80: AMap keywords must never contain lone surrogates.
  for (let trial = 0; trial < 200; trial += 1) {
    const padLen = 70 + (trial % 12);
    const emoji = trial % 2 === 0 ? "🍜" : "🍣";
    const name = "A".repeat(padLen) + emoji.repeat(8);
    let capturedKeyword = "";
    await executePlacePhotoResolve(
      { name, address: "上海市黃浦區進賢路130號", latitude: 31.22, longitude: 121.46, locationProvider: "amap" },
      {
        publicOrigin: "https://api.example",
        env: { AMAP_USAGE_AUTHORIZED: "true", AMAP_WEB_SERVICE_KEY: "amap-key" },
        fetchImpl: async (input) => {
          const url = new URL(String(input));
          capturedKeyword = url.searchParams.get("keywords") ?? "";
          return Response.json({ status: "1", pois: [] });
        },
      },
    );
    assert.ok(capturedKeyword.length > 0);
    assert.equal(hasLoneSurrogate(capturedKeyword), false, `lone surrogate leaked on trial ${trial}`);
  }

  // Proxy redirect: strips case-insensitive KEY query param on CDN hop AND cancels redirect body.
  let redirectBodyCancelled = false;
  let cdnUrl = "";
  let cdnHadHeader = false;
  const proxyRes = await executePlacePhotoProxy(
    new URL("https://api.example/v0/places/photo?ref=legacy%3AAbcDef123456&maxWidth=640"),
    {
      env: { GOOGLE_PLACES_API_KEY: "SECRET_GOOGLE_KEY" },
      fetchImpl: async (input, init) => {
        const url = String(input);
        if (url.includes("maps.googleapis.com")) {
          const stream = new ReadableStream({
            start(controller) {
              controller.enqueue(new TextEncoder().encode("redirect"));
            },
            cancel() {
              redirectBodyCancelled = true;
            },
          });
          return new Response(stream, {
            status: 302,
            headers: { location: "https://lh3.googleusercontent.com/p/photo123?KEY=SECRET_GOOGLE_KEY&w=640" },
          });
        }
        cdnUrl = url;
        cdnHadHeader = Boolean((init?.headers as Record<string, string> | undefined)?.["X-Goog-Api-Key"]);
        return new Response(new Uint8Array([0xff, 0xd8, 0xff, 0xd9]), {
          status: 200,
          headers: { "content-type": "image/jpeg" },
        });
      },
    },
  );
  assert.equal(proxyRes.statusCode, 200);
  assert.equal(redirectBodyCancelled, true, "3xx redirect body must be cancelled");
  assert.equal(cdnHadHeader, false, "X-Goog-Api-Key must never be forwarded to CDN host");
  assert.ok(!cdnUrl.includes("SECRET_GOOGLE_KEY"), "case-insensitive KEY param must be stripped on CDN redirect");

  // Bounded AMap deadline: once budget drops below 500ms after first pass, second domestic pass is skipped.
  let amapCalls = 0;
  await executePlacePhotoResolve(
    { name: "蘭心餐廳", address: "進賢路130號", latitude: 31.22, longitude: 121.46, locationProvider: "amap" },
    {
      publicOrigin: "https://api.example",
      timeoutMs: 100,
      env: {
        AMAP_USAGE_AUTHORIZED: "true",
        AMAP_INTERNATIONAL_WEB_SERVICE_KEY: "intl-key",
        AMAP_WEB_SERVICE_KEY: "dom-key",
      },
      fetchImpl: async () => {
        amapCalls += 1;
        return Response.json({
          status: "1",
          pois: [{ id: "B1", name: "蘭心餐廳", address: "進賢路130號", location: "121.46,31.22", photos: [] }],
        });
      },
    },
  );
  assert.equal(amapCalls, 0, "AMap lookup must skip cleanly when total deadlineMs < 500ms");
  assert.ok(rng() >= 0);
});

// ============================================================================
// 6. mapsExperienceTools & assistantQuery 200-Trial Property Suite
// ============================================================================

test("property: mapsExperienceTools SSRF/stream-cancel + assistantQuery grounding invariants across 200 trials", async () => {
  const rng = mulberry32(202612046);

  // Oversized Maps Tools response cancels reader and returns null cleanly.
  let mapsToolsCancelled = false;
  const mtResult = await resolveMapsUrlsWithMapsTools(["https://maps.app.goo.gl/abc123"], {
    env: { GOOGLE_MAPS_TOOLS_API_KEY: "mt-key" },
    fetchImpl: async () => {
      const stream = new ReadableStream({
        pull(controller) {
          controller.enqueue(new Uint8Array(64 * 1024).fill(65));
        },
        cancel() {
          mapsToolsCancelled = true;
        },
      });
      return new Response(stream, { status: 200, headers: { "content-type": "application/json" } });
    },
  });
  assert.equal(mtResult, null);
  assert.equal(mapsToolsCancelled, true, "oversized Maps Tools stream must be cancelled");

  // 200 adversarial SSRF/URL inputs must all be rejected by normalizeGoogleMapsUrl.
  const badUrls = [
    "http://maps.app.goo.gl/abc",
    "https://user:pass@maps.app.goo.gl/abc",
    "https://maps.app.goo.gl:8443/abc",
    "https://maps.app.goo.gl/",
    "https://goo.gl/other/abc",
    "https://www.google.com/search?q=ramen",
    "https://[::1]/maps/place/foo",
    "https://169.254.169.254/maps",
    "https://maps.google.com.evil.com/maps",
    "https://maps.app.goo.gl/abc\r\nX-Injected: 1",
    "javascript:alert(1)",
  ];
  for (let i = 0; i < 200; i += 1) {
    assert.equal(normalizeGoogleMapsUrl(badUrls[i % badUrls.length]), null);
  }

  // assistantQuery: 200 trials verifying supportsGroundingSources gate, model candidate invariants, and <= 6 groundingPlaces.
  for (let trial = 0; trial < 200; trial += 1) {
    const optIn = rng() < 0.5;
    const cfg = resolveAssistantGroundingConfig({
      query: "What is open now?",
      locale: "en",
      city: "Taipei",
      supportsGroundingSources: optIn,
      places: [{ id: "tw-1", name: "Spot", city: "Taipei", latitude: 25.033, longitude: 121.565, status: "want_to_go" }],
    });
    assert.equal(cfg.enableGoogleMaps, optIn);

    const envModels = rng() < 0.5 ? "gemini-1.5-flash,models/gemini-3.5-flash" : "";
    const resolvedModels = resolveAssistantGeminiModels({ SAVE_GEMINI_PROXY_MODELS: envModels });
    assert.ok(resolvedModels.length >= 1 && resolvedModels.length <= 4);
    assert.ok(resolvedModels.includes("gemini-2.5-flash"), "gemini-2.5-flash fallback must always be included");
    assert.ok(resolvedModels.every((m) => !/^gemini-1\.5/i.test(m) && !m.startsWith("models/")));

    const groundingPlaces = extractGroundingPlacesFromGeminiResponse({
      candidates: [
        {
          groundingMetadata: {
            groundingChunks: Array.from({ length: 12 }, (_, idx) => ({
              maps: {
                title: `Place ${idx}`,
                uri: idx % 3 === 0 ? badUrls[idx % badUrls.length] : `https://maps.google.com/?cid=${trial}_${idx}`,
                placeId: `places/ChIJ_${trial}_${idx}`,
              },
            })),
          },
        },
      ],
    });
    assert.ok(groundingPlaces.length <= ASSISTANT_MAX_GROUNDING_PLACES);
    assert.ok(groundingPlaces.every((p) => p.uri.startsWith("https://")));
  }
});

// ============================================================================
// 7. savedPlaceLimit 200-Trial Consolidation & 50-Cap + server.ts Bearer 401 Invariant
// ============================================================================

test("property: savedPlaceLimit consolidation determinism & 50-cap + server.ts rejects malformed Bearer JWT with 401 (never 500)", async () => {
  const rng = mulberry32(202612047);
  assert.equal(freeSavedPlaceLimit, 50);

  for (let trial = 0; trial < 200; trial += 1) {
    const count = 4 + Math.floor(rng() * 25);
    const places: SavedPlaceIdentity[] = Array.from({ length: count }, (_, idx) => ({
      id: `p-${trial}-${idx}`,
      name: `Venue ${idx % 6}`,
      address: `Addr ${idx % 4}`,
      latitude: rng() < 0.7 ? 25.033 + (idx % 3) * 0.0005 : null,
      longitude: rng() < 0.7 ? 121.565 + (idx % 3) * 0.0005 : null,
      google_place_id: rng() < 0.35 ? `ChIJ_g_${idx % 5}` : null,
      created_at: new Date(1_700_000_000_000 + Math.floor(rng() * 10) * 1000),
    }));
    const groupsA = consolidatedSavedPlaceGroups(places);
    const groupsB = consolidatedSavedPlaceGroups([...places].reverse());
    assert.deepEqual(
      groupsA.map((g) => g.memberIDs),
      groupsB.map((g) => g.memberIDs),
      `consolidation must be invariant to input order on trial ${trial}`,
    );
    // Every member of a group must match its representative.
    const byId = new Map(places.map((p) => [String(p.id), p]));
    for (const group of groupsA) {
      for (const memberId of group.memberIDs) {
        const member = byId.get(memberId);
        assert.ok(member);
        assert.equal(savedPlacesMatch(group.representative, member), true);
      }
    }

    const currentCount = 10 + (trial % 12);
    const isNew = trial % 3 !== 0;
    const tier = trial % 5 === 0 ? "pro" : "free";
    const decision = decideSavedPlaceInsert({ tier, savedPlaceCount: currentCount, isNewPlace: isNew });
    if (!isNew || tier === "pro" || currentCount < 50) {
      assert.equal(decision, "allowed");
    } else {
      assert.equal(decision, "over_free_limit");
    }
  }

  // Server auth invariant (#335 counterexample): verifiedPrivySubject MUST wrap jwtVerify failures
  // into ApiError(401, "Invalid bearer token") so malformed/non-JWT bearer tokens return 401, never 500.
  const serverSource = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const fnStart = serverSource.indexOf("async function verifiedPrivySubject(");
  const fnEnd = serverSource.indexOf("function subjectFromPayload(", fnStart);
  assert.ok(fnStart > 0 && fnEnd > fnStart);
  const verifiedFn = serverSource.slice(fnStart, fnEnd);
  assert.match(verifiedFn, /try\s*\{[\s\S]*jwtVerify\(/);
  assert.match(verifiedFn, /throw new ApiError\(401,\s*"Invalid bearer token"\)/);
});

// ============================================================================
// 8. Verifier INV-04, INV-05, INV-14 Counterexample & Property Tests
// ============================================================================

test("property: INV-04 (Google Mainland GCJ-02/WGS-84 photo parity), INV-05 (cross-datum Mainland dedup), INV-14 (atomic editorial batch)", async () => {
  const rng = mulberry32(202612048);

  // INV-04: When Google Places returns a Mainland China candidate in GCJ-02 (exact Shanghai coords),
  // a request with coordinateSystem: "GCJ-02" OR "WGS84" must STILL match within 300m,
  // while a distant branch (>1.5km) must still be rejected.
  const shanghaiWgs = { lat: 31.237863, lng: 121.482205 };
  const shanghaiGcj = forwardWgs84ToGcj02(shanghaiWgs.lat, shanghaiWgs.lng);

  for (const [reqSystem, reqLat, reqLng] of [
    ["GCJ-02", shanghaiGcj.latitude, shanghaiGcj.longitude],
    ["WGS84", shanghaiWgs.lat, shanghaiWgs.lng],
  ] as const) {
    const res = await executePlacePhotoResolve(
      {
        name: "大壺春（四川中路店）",
        latitude: reqLat,
        longitude: reqLng,
        coordinateSystem: reqSystem,
      },
      {
        publicOrigin: "https://api.example",
        env: { GOOGLE_PLACES_API_KEY: "google-key" },
        fetchImpl: async () =>
          Response.json({
            places: [
              {
                id: "ChIJ_shanghai_gcj02_google",
                location: { latitude: shanghaiGcj.latitude, longitude: shanghaiGcj.longitude },
                photos: [{ name: "places/ChIJ_shanghai_gcj02_google/photos/gcj02_match" }],
              },
            ],
          }),
      },
    );
    assert.equal(res.statusCode, 200, `INV-04: ${reqSystem} request must match Google Mainland GCJ-02 candidate`);
    if (res.statusCode === 200) {
      assert.match(res.body.url, /gcj02_match/);
    }
  }

  // Known-datum AMap regression (PRRT_kwDOTYZUp86_lHPT): an explicit WGS84 Shanghai request MUST reject
  // a known WGS84 international AMap candidate ~480m away (never treat a known WGS84 AMap match as GCJ-02).
  const amapShiftedReject = await executePlacePhotoResolve(
    {
      name: "大壺春",
      latitude: shanghaiWgs.lat,
      longitude: shanghaiWgs.lng,
      coordinateSystem: "WGS84",
      locationProvider: "amap",
    },
    {
      publicOrigin: "https://api.example",
      env: {
        AMAP_USAGE_AUTHORIZED: "true",
        AMAP_INTERNATIONAL_WEB_SERVICE_KEY: "intl-key",
      },
      fetchImpl: async () =>
        Response.json({
          status: "1",
          pois: [
            {
              id: "B00155SHIFTED",
              name: "大壺春（另一家分店）",
              address: "上海市",
              location: `${shanghaiGcj.longitude},${shanghaiGcj.latitude}`,
              photos: [{ url: "https://store.is.autonavi.com/showpic/shifted_wrong_branch" }],
            },
          ],
        }),
    },
  );
  assert.equal(
    amapShiftedReject.statusCode,
    404,
    "explicit WGS84 request must reject a known WGS84 international AMap branch ~480m away",
  );

  // INV-05: Cross-datum Mainland China consolidation across 200 random Mainland venues:
  // WGS84 and GCJ-02 representations of the exact same venue MUST consolidate into 1 canonical place,
  // while two distinct venues with identical raw numbers (~480m apart across datums) MUST stay separate.
  for (let trial = 0; trial < 200; trial += 1) {
    const lat = 27.0 + rng() * 13.0;
    const lon = 103.0 + rng() * 18.0;
    const gcj = forwardWgs84ToGcj02(lat, lon);
    const wgsRow: SavedPlaceIdentity = {
      id: `wgs-${trial}`,
      name: `蘭心餐廳 ${trial}`,
      latitude: lat,
      longitude: lon,
      coordinate_system: "WGS84",
      created_at: "2026-01-01T00:00:00Z",
    };
    const gcjRow: SavedPlaceIdentity = {
      id: `gcj-${trial}`,
      name: `蘭心餐廳 ${trial}`,
      latitude: gcj.latitude,
      longitude: gcj.longitude,
      coordinate_system: trial % 2 === 0 ? "GCJ-02" : "GCJ02",
      created_at: "2026-01-02T00:00:00Z",
    };
    assert.equal(savedPlacesMatch(wgsRow, gcjRow), true, `INV-05: same Mainland venue across WGS84/GCJ-02 must match on trial ${trial}`);
    assert.equal(consolidatedSavedPlaceGroups([wgsRow, gcjRow]).length, 1);

    // Same raw numbers in different datums inside Mainland China are ~480m apart -> must NOT merge.
    const rawMismatchGcj: SavedPlaceIdentity = {
      ...gcjRow,
      id: `raw-mismatch-${trial}`,
      latitude: lat,
      longitude: lon,
    };
    assert.equal(savedPlacesMatch(wgsRow, rawMismatchGcj), false, "raw same numbers across WGS84/GCJ-02 in Mainland (~480m apart) must not match");
  }

  // INV-14: upsertEditorialDiscoveryBatch executes atomically inside BEGIN ... COMMIT on pool.connect(),
  // and issues ROLLBACK + releases client on mid-batch failure.
  const executedSql: string[] = [];
  let released = false;
  const mockPool = {
    query: async () => {
      throw new Error("pool.query must not be called directly when pool.connect is available");
    },
    connect: async () => ({
      query: async (sql: string) => {
        const trimmed = sql.trim().toLowerCase();
        executedSql.push(trimmed.split(/\s+/)[0] ?? trimmed);
        if (trimmed.startsWith("insert into editorial_canonical_places")) {
          return { rows: [{ id: "11111111-1111-4111-8111-111111111111" }] };
        }
        return { rows: [] };
      },
      release: () => {
        released = true;
      },
    }),
  };
  const batchRes = await upsertEditorialDiscoveryBatch(mockPool, {
    places: [
      {
        provider: "amap",
        providerPlaceID: "B00155TX1",
        name: "大壺春",
        address: "上海市黃浦區四川中路136號",
        city: "上海",
        category: "food",
        latitude: 31.2359,
        longitude: 121.4867,
        coordinateSystem: "GCJ02",
      },
    ],
    links: [
      {
        placeProvider: "amap",
        placeProviderID: "B00155TX1",
        platform: "threads",
        externalPostID: "PostTx1",
        sourceURL: "https://www.threads.com/@savvysave_/post/PostTx1",
        title: "上海生煎",
      },
    ],
  });
  assert.equal(batchRes.placesUpserted, 1);
  assert.equal(batchRes.linksUpserted, 1);
  assert.equal(released, true);
  assert.equal(executedSql[0], "begin");
  assert.equal(executedSql.at(-1), "commit");

  // Mid-batch failure must ROLLBACK and release client.
  const failSql: string[] = [];
  let failReleased = false;
  await assert.rejects(
    () =>
      upsertEditorialDiscoveryBatch(
        {
          query: async () => ({ rows: [] }),
          connect: async () => ({
            query: async (sql: string) => {
              const first = sql.trim().toLowerCase().split(/\s+/)[0] ?? "";
              failSql.push(first);
              if (sql.includes("insert into editorial_place_social_links")) {
                throw new Error("simulated link failure");
              }
              if (sql.includes("insert into editorial_canonical_places")) {
                return { rows: [{ id: "11111111-1111-4111-8111-111111111111" }] };
              }
              return { rows: [] };
            },
            release: () => {
              failReleased = true;
            },
          }),
        },
        {
          places: [
            {
              provider: "amap",
              providerPlaceID: "B00155TX2",
              name: "大壺春",
              address: "上海市",
              city: "上海",
              category: "food",
              latitude: 31.2359,
              longitude: 121.4867,
              coordinateSystem: "GCJ02",
            },
          ],
          links: [
            {
              placeProvider: "amap",
              placeProviderID: "B00155TX2",
              platform: "threads",
              externalPostID: "PostTx2",
              sourceURL: "https://www.threads.com/@savvysave_/post/PostTx2",
              title: "上海生煎",
            },
          ],
        },
      ),
    /simulated link failure/,
  );
  assert.equal(failReleased, true);
  assert.equal(failSql[0], "begin");
  assert.equal(failSql.at(-1), "rollback");
});

// ============================================================================
// 9. Map-Safe Pin Photo G6 & SSRF Property Invariant (200+ Seeded Trials)
// ============================================================================

test("property: mapSafeOnly URL validators and resolver NEVER emit Google/proxy/SSRF/private URLs across 200+ adversarial trials", async () => {
  const rng = mulberry32(202612049);
  const forbiddenUrls = [
    "https://lh3.googleusercontent.com/p/photo.jpg",
    "https://lh3.googleusercontent.com./p/photo.jpg",
    "https://places.googleapis.com/v1/places/ChIJ123/photos/p1/media",
    "https://maps.googleapis.com/maps/api/place/photo?photo_reference=abc",
    "https://maps.googleapis.com./maps/api/place/photo?photo_reference=abc",
    "https://maps.google.com/?cid=123",
    "https://maps.google.com./?cid=123",
    "https://maps.app.goo.gl/short1",
    "https://g.co/kgs/12345",
    "https://g.co./kgs/12345",
    "https://encrypted-tbn0.gstatic.com/images?q=tbn:123",
    "https://geo0.ggpht.com/cbk?panoid=123",
    "https://api.savvy.example/v0/places/photo?ref=places/a/photos/b",
    "https://api.savvy.example//v0/places/photo?ref=places/a/photos/b",
    "https://api.savvy.example//v0//places//photo?ref=places/a/photos/b",
    "https://api.savvy.example/%76%30/places/photo?ref=places/a/photos/b",
    "https://api.savvy.example/v0%2Fplaces%2Fphoto?ref=places/a/photos/b",
    "http://cdn.example/insecure.jpg",
    "https://user:pass@cdn.example/a.jpg",
    "https://cdn.example:8443/a.jpg",
    "https://127.0.0.1/a.jpg",
    "https://127.0.0.1./a.jpg",
    "https://169.254.169.254/latest/meta-data",
    "https://169.254.169.254./latest/meta-data",
    "https://10.0.0.5/internal.jpg",
    "https://[::1]/a.jpg",
    "https://[::ffff:127.0.0.1]/a.jpg",
    "https://localhost/a.jpg",
    "https://localhost./a.jpg",
    "https://printer.local/a.jpg",
    "https://printer.local./a.jpg",
    "https://metadata.internal/a.jpg",
    "https://metadata.internal./a.jpg",
    "https://intranet/a.jpg",
    "https://cdn.example/a.jpg\r\nX-Injected: 1",
    "javascript:alert(1)",
  ];
  for (let i = 0; i < 200; i += 1) {
    const candidate = forbiddenUrls[i % forbiddenUrls.length]!;
    assert.equal(
      normalizeMapSafePublicHttpsUrl(candidate, "https://api.savvy.example"),
      null,
      `normalizeMapSafePublicHttpsUrl must reject ${candidate}`,
    );
    assert.equal(
      normalizeWikimediaThumbnailUrl(candidate),
      null,
      `normalizeWikimediaThumbnailUrl must reject ${candidate}`,
    );
  }

  // Non-upload.wikimedia.org or generic SVG/flag Wikimedia URLs must always be rejected.
  const badWikiUrls = [
    "https://en.wikipedia.org/wiki/File:Taipei_101.jpg",
    "https://upload.wikimedia.org/wikipedia/commons/a/ab/Flag_of_Taiwan.svg",
    "https://upload.wikimedia.org/wikipedia/commons/a/ab/Map_locator.png",
    "https://upload.wikimedia.org/wikipedia/commons/a/ab/Logo.svg",
    "https://evil.example/upload.wikimedia.org/a.jpg",
  ];
  for (const bad of badWikiUrls) {
    assert.equal(normalizeWikimediaThumbnailUrl(bad), null, `bad Wikimedia URL must be rejected: ${bad}`);
  }

  // Randomized 50-trial resolver sweep confirming mapSafeOnly=true NEVER returns requiresGoogleAttribution=true
  // or any Google/proxy URL, even when GOOGLE_PLACES_API_KEY is configured and upstream returns adversarial og:image/wiki URLs.
  for (let trial = 0; trial < 50; trial += 1) {
    const injectBad = rng() < 0.5;
    const ogImg = injectBad
      ? forbiddenUrls[trial % forbiddenUrls.length]!
      : `https://blog.example/photos/spot_${trial}.jpg`;
    const res = await executePlacePhotoResolve(
      {
        name: `Taipei Spot ${trial}`,
        latitude: 25.03 + (trial % 5) * 0.002,
        longitude: 121.56 + (trial % 5) * 0.002,
        mapSafeOnly: true,
        sourceUrl: `https://blog.example/post/${trial}`,
      },
      {
        publicOrigin: "https://api.savvy.example",
        env: { GOOGLE_PLACES_API_KEY: "google-key" },
        fetchImpl: async (input) => {
          const url = String(input);
          assert.ok(!url.includes("googleapis.com"), "mapSafeOnly must never hit Google Places");
          if (url.includes("blog.example")) {
            return new Response(`<meta property="og:image" content="${ogImg}">`, {
              status: 200,
              headers: { "content-type": "text/html" },
            });
          }
          return Response.json({
            query: {
              pages: {
                "1": {
                  title: `Taipei Spot ${trial}`,
                  thumbnail: {
                    source: injectBad
                      ? badWikiUrls[trial % badWikiUrls.length]
                      : `https://upload.wikimedia.org/wikipedia/commons/thumb/spot_${trial}.jpg`,
                  },
                },
              },
            },
          });
        },
      },
    );
    if (res.statusCode === 200) {
      assert.equal(res.body.requiresGoogleAttribution, false);
      assert.notEqual(res.body.provider, "google_places");
      for (const u of res.body.photoUrls) {
        assert.ok(normalizeMapSafePublicHttpsUrl(u, "https://api.savvy.example") !== null);
      }
    } else {
      assert.equal(res.statusCode, 404);
    }
  }
});


// ============================================================================
// P3-01. Savvy AI Non-Leak & Zero-Markdown Output Invariant (200 Seeded Trials)
// ============================================================================

test("P3-01: Savvy AI never leaks broken/drifted JSON envelopes, preserves valid quoted prose, strips Markdown noise, and bounds matched IDs across 200 trials", () => {
  const rng = mulberry32(2026120601);
  const request = normalizeAssistantQueryRequest({
    query: "Recommend dinner spots from my saved list",
    locale: "en",
    places: [
      { id: "p-1", name: "Din Tai Fung", address: "194 Xinyi Rd, Taipei", city: "Taipei", latitude: 25.0338, longitude: 121.5297 },
      { id: "p-2", name: "Simple Kaffa", address: "27 Zhongxiao E Rd, Taipei", city: "Taipei", latitude: 25.0441, longitude: 121.5293 },
      { id: "p-3", name: "Fuhang Soy Milk", address: "108 Zhongxiao E Rd, Taipei", city: "Taipei", latitude: 25.0442, longitude: 121.5248 },
    ],
  });
  const allowedIds = new Set(request.places.map((p) => p.id));

  // INV-E2 Counterexample 1: drifted/truncated/single-quoted JSON MUST NEVER leak even when groundingEnabled=true.
  const brokenEnvelopes = [
    `{"reply": "Go to Din Tai Fung", "ids": [`,
    `{'answer': 'Go to Din Tai Fung'`,
    `{"ans`,
    `[{"name": "Din Tai Fung"}`,
    "```json\n{\"reply\": \"Try Simple Kaffa\"\n",
    `{"answer": "nested", "matchedPlaceIds": ["p-1"`,
  ];
  for (const broken of brokenEnvelopes) {
    assert.equal(looksLikeJsonEnvelope(broken), true, `must classify broken envelope as JSON: ${broken}`);
    const wrapped = JSON.stringify({ candidates: [{ content: { parts: [{ text: broken }] } }] });
    let result: { parsed: unknown } | null = null;
    try {
      result = parseGeminiCandidateResponse(wrapped, true);
    } catch {
      continue;
    }
    if (result?.parsed) {
      const sanitized = sanitizeAssistantModelOutput(result.parsed, request, "gemini-2.5-flash");
      if (sanitized) {
        assert.ok(!sanitized.answer.trim().startsWith("{"), `raw JSON leaked: ${sanitized.answer}`);
        assert.ok(!sanitized.answer.includes(`"matchedPlaceIds"`));
      }
    }
  }

  // INV-E2 Counterexample 2: valid JSON whose prose quotes `"answer":` MUST NOT false-trip sanitize_empty.
  const quotedProsePayload = JSON.stringify({
    candidates: [
      {
        content: {
          parts: [
            {
              text: JSON.stringify({
                answer: `The clue says "answer": yes — start at Din Tai Fung!`,
                matchedPlaceIds: ["p-1"],
                taxiCard: null,
              }),
            },
          ],
        },
      },
    ],
  });
  const quotedParsed = parseGeminiCandidateResponse(quotedProsePayload, true);
  const quotedSanitized = sanitizeAssistantModelOutput(quotedParsed.parsed, request, "gemini-2.5-flash");
  assert.ok(quotedSanitized !== null, "valid prose quoting '\"answer\":' must survive sanitization");
  assert.match(quotedSanitized.answer, /Din Tai Fung/);
  assert.deepEqual(quotedSanitized.matchedPlaceIds, ["p-1"]);

  // 200 seeded trials fuzzing Markdown noise, hallucinated IDs, and nested JSON envelopes.
  for (let trial = 0; trial < 200; trial += 1) {
    const mode = trial % 4;
    if (mode === 0) {
      const noisyAnswer = `### Top Picks\n* **Din Tai Fung** — try __xiaolongbao__ at *Xinyi* (#${trial})\n- **Simple Kaffa** for coffee`;
      const rawIds = [
        "p-1",
        rng() < 0.5 ? "p-2" : "hallucinated-id-999",
        "p-1",
        `evil-${trial}`,
      ];
      const taxiPlaceId = rng() < 0.5 ? "p-2" : "hallucinated-taxi-id";
      const out = sanitizeAssistantModelOutput(
        {
          answer: noisyAnswer,
          matchedPlaceIds: rawIds,
          taxiCard: { placeId: taxiPlaceId, localName: "興波咖啡", localAddress: "忠孝東路二段27號" },
        },
        request,
        "gemini-2.5-flash",
      );
      assert.ok(out !== null);
      assert.ok(!out.answer.includes("**"), `raw ** leaked: ${out.answer}`);
      assert.ok(!/^#{1,6}\s/m.test(out.answer), `raw ### heading leaked: ${out.answer}`);
      assert.ok(!/^\*\s+/m.test(out.answer), `raw * bullet leaked: ${out.answer}`);
      assert.ok(out.matchedPlaceIds.every((id) => allowedIds.has(id)));
      assert.equal(new Set(out.matchedPlaceIds).size, out.matchedPlaceIds.length);
      if (taxiPlaceId === "p-2") {
        assert.equal(out.taxiCard?.placeId, "p-2");
      } else {
        assert.equal(out.taxiCard, null);
      }
    } else if (mode === 1) {
      // Nested JSON envelope stuffed inside `raw.answer` must be rejected.
      const nested = sanitizeAssistantModelOutput(
        {
          answer: `{"answer": "inner ${trial}", "matchedPlaceIds": ["p-1"], "taxiCard": null}`,
          matchedPlaceIds: ["p-1"],
          taxiCard: null,
        },
        request,
        "gemini-2.5-flash",
      );
      assert.equal(nested, null);
    } else if (mode === 2) {
      // Drifted unparseable JSON under groundingEnabled=true must throw instead of leaking.
      const drifted = `{"response_${trial}": "Visit Fuhang Soy Milk", "places": [`;
      const wrapped = JSON.stringify({ candidates: [{ content: { parts: [{ text: drifted }] } }] });
      assert.throws(() => parseGeminiCandidateResponse(wrapped, true), /Invalid Gemini JSON/);
    } else {
      // Pure natural-language grounded prose survives without raw asterisks.
      const prose = stripAssistantMarkdownNoise(`Visit **Fuhang Soy Milk** early at 7am (trial ${trial}).`);
      assert.ok(!prose.includes("**"));
      const wrapped = JSON.stringify({ candidates: [{ content: { parts: [{ text: prose }] } }] });
      const parsed = parseGeminiCandidateResponse(wrapped, true);
      const out = sanitizeAssistantModelOutput(parsed.parsed, request, "gemini-2.5-flash");
      assert.ok(out !== null && out.answer.includes("Fuhang Soy Milk"));
    }
  }
});

// ============================================================================
// P3-02. Daily AI Quota State Machine (200 Seeded Trials + INV-B4 Fail-Closed)
// ============================================================================

test("P3-02: DailyAIQuotaStore state machine preserves 10/day Free cap, unlimited Pro, UTC rollover, fail-closed 503, and pre-validation in server.ts across 200 trials", async () => {
  const rng = mulberry32(2026120602);
  let nowMs = Date.UTC(2026, 11, 6, 12, 0, 0);
  const dbTable = new Map<string, number>();
  let dbMode: "ok" | "transient" | "42P01" = "ok";

  const pool: DailyAIQuotaQueryable = {
    async query(sql, values = []) {
      if (dbMode === "transient") throw new Error("ECONNRESET");
      if (dbMode === "42P01") {
        const err = new Error("relation daily_ai_quota_usage does not exist") as Error & { code?: string };
        err.code = "42P01";
        throw err;
      }
      const key = `${String(values[0])}|${String(values[1])}`;
      if (sql.includes("insert into daily_ai_quota_usage")) {
        const limit = Number(values[2]);
        const current = dbTable.get(key) ?? 0;
        if (current >= limit) return { rows: [] };
        const next = current + 1;
        dbTable.set(key, next);
        return { rows: [{ used_count: next }] };
      }
      if (sql.includes("update daily_ai_quota_usage")) {
        const current = dbTable.get(key) ?? 0;
        const next = Math.max(0, current - 1);
        dbTable.set(key, next);
        return { rows: [{ used_count: next }] };
      }
      throw new Error(`Unexpected SQL: ${sql}`);
    },
  };

  const store = new DailyAIQuotaStore({ pool, freeLimit: FREE_DAILY_AI_LIMIT, maxTrackedUsers: 4, now: () => nowMs });
  const users = ["free-a", "free-b", "free-c", "pro-a"];
  const expectedDb = new Map<string, number>();
  const currentDay = () => new Date(nowMs).toISOString().slice(0, 10);

  for (let step = 0; step < 200; step += 1) {
    if (step === 100) nowMs += 24 * 60 * 60 * 1_000; // UTC day rollover
    const userId = users[Math.floor(rng() * users.length)]!;
    const tier = userId.startsWith("pro-") ? "pro" : "free";
    const key = `${userId}|${currentDay()}`;

    const roll = rng();
    if (roll < 0.15 && tier === "free") {
      // Transient DB error MUST fail closed (503) and NEVER mutate DB or memory counters.
      dbMode = "transient";
      const beforeTracked = store.trackedUserCount;
      await assert.rejects(
        () => store.consume(userId, "free"),
        (err: unknown) => err instanceof DailyAIQuotaUnavailableError && err.status === 503,
      );
      assert.equal(store.trackedUserCount, beforeTracked);
      dbMode = "ok";
    } else if (roll < 0.25 && tier === "free") {
      // Missing relation (42P01) uses memory storage only and refunds memory only.
      dbMode = "42P01";
      const d = await store.consume(userId, "free");
      assert.equal(d.tier, "free");
      if (d.tier === "free") {
        assert.equal(d.storage, "memory");
        assert.ok(store.trackedUserCount <= 4);
        if (d.allowed) {
          dbMode = "ok";
          const refunded = await store.refund(userId, d.dayKey, d.storage);
          assert.equal(refunded.tier === "free" && refunded.storage, "memory");
        }
      }
      dbMode = "ok";
      assert.equal(dbTable.get(key) ?? 0, expectedDb.get(key) ?? 0, "42P01 refund must never mutate DB count");
    } else if (roll < 0.8) {
      const d = await store.consume(userId, tier);
      if (tier === "pro") {
        assert.equal(d.allowed, true);
        assert.equal(d.tier, "pro");
      } else {
        const prev = expectedDb.get(key) ?? 0;
        if (prev < FREE_DAILY_AI_LIMIT) {
          assert.equal(d.allowed, true);
          expectedDb.set(key, prev + 1);
          assert.equal(d.used, prev + 1);
        } else {
          assert.equal(d.allowed, false);
          assert.equal(d.used, FREE_DAILY_AI_LIMIT);
        }
      }
    } else if (tier === "free") {
      const prev = expectedDb.get(key) ?? 0;
      const refunded = await store.refund(userId, currentDay(), "db");
      const next = Math.max(0, prev - 1);
      expectedDb.set(key, next);
      assert.equal(refunded.used, next);
      assert.ok(refunded.used >= 0);
    }
    assert.ok((dbTable.get(key) ?? 0) <= FREE_DAILY_AI_LIMIT);
  }

  // Verify server.ts validates payloads BEFORE consuming daily AI quota (INV-B4).
  const serverSource = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const assistantFn = serverSource.slice(
    serverSource.indexOf("async function handleAssistantQuery"),
    serverSource.indexOf("async function handleScreenshotCapture"),
  );
  assert.ok(
    assistantFn.indexOf("normalizeAssistantQueryRequest(body)") > 0
    && assistantFn.indexOf("normalizeAssistantQueryRequest(body)") < assistantFn.indexOf("dailyAIQuotaStore.consume"),
    "handleAssistantQuery must validate body before consuming daily quota",
  );
  const screenshotFn = serverSource.slice(
    serverSource.indexOf("async function handleScreenshotCapture"),
    serverSource.indexOf("async function handleGoogleMapsListImport"),
  );
  assert.ok(
    screenshotFn.indexOf("validateScreenshotCaptureBody(body)") > 0
    && screenshotFn.indexOf("validateScreenshotCaptureBody(body)") < screenshotFn.indexOf("dailyAIQuotaStore.consume"),
    "handleScreenshotCapture must validate body before consuming daily quota",
  );
});

// ============================================================================
// P3-03. Google Maps Shared List Importer Fuzzing (200 Seeded Trials + INV-E3B)
// ============================================================================

test("P3-03: googleMapsListImport accepts regional ccTLDs, blocks SSRF lookalikes, rejects (0,0), and avoids lone UTF-16 surrogates across 200 trials", () => {
  const rng = mulberry32(2026120603);
  const validHosts = [
    "www.google.com",
    "maps.google.com",
    "google.com",
    "www.google.com.tw",
    "maps.google.co.jp",
    "www.google.com.hk",
    "www.google.co.uk",
    "www.google.com.sg",
    "www.google.de",
    "www.google.fr",
  ];
  for (const host of validHosts) {
    const url = parseTrustedGoogleMapsUrl(`https://${host}/maps/placelists/list/AbCdEfGhIj12345`);
    assert.equal(extractGoogleMapsListId(url), "AbCdEfGhIj12345", `must extract listId for ${host}`);
  }
  assert.equal(parseTrustedGoogleMapsUrl("https://maps.app.goo.gl/abc123XYZ").hostname, "maps.app.goo.gl");

  const hostileUrls = [
    "http://www.google.com/maps/placelists/list/AbCdEfGhIj12345",
    "https://user:pass@www.google.com/maps/placelists/list/AbCdEfGhIj12345",
    "https://www.google.com:8443/maps/placelists/list/AbCdEfGhIj12345",
    "https://www.google.com.evil.com/maps/placelists/list/AbCdEfGhIj12345",
    "https://evil.google.com/maps/placelists/list/AbCdEfGhIj12345",
    "https://maps.google.com.tw.attacker.org/maps/placelists/list/AbCdEfGhIj12345",
    "https://google.local/maps/placelists/list/AbCdEfGhIj12345",
    "https://google.zz/maps/placelists/list/AbCdEfGhIj12345",
    "https://google.io/maps/placelists/list/AbCdEfGhIj12345",
    "https://google.ai/maps/placelists/list/AbCdEfGhIj12345",
    "https://169.254.169.254/latest/meta-data",
    "https://127.0.0.1/maps/placelists/list/AbCdEfGhIj12345",
  ];
  for (const hostile of hostileUrls) {
    assert.throws(() => parseTrustedGoogleMapsUrl(hostile), GoogleMapsListInputError, `must reject ${hostile}`);
  }

  // 200 seeded payload trials testing prefixes, Null Island (0,0), astral emoji title clamping, dedup, and 500-item cap.
  const listId = "ListId_1234567890";
  for (let trial = 0; trial < 200; trial += 1) {
    const emojiTitle = `${"a".repeat(199)}🍜🍕✨${"b".repeat(20)}`;
    const rowCount = 4 + Math.floor(rng() * 12);
    const rows: unknown[] = [
      // Always inject a Null Island (0,0) row to prove it is dropped every trial!
      [null, [null, null, null, null, "Null Island St", [null, null, 0, 0], ["0x0", "0x1"]], "Ghost Place"],
    ];
    for (let i = 0; i < rowCount; i += 1) {
      const dup = i > 0 && rng() < 0.3;
      const idx = dup ? 0 : i;
      const lat = 25.01 + idx * 0.005;
      const lng = 121.51 + idx * 0.005;
      rows.push([
        null,
        [null, null, null, null, `Addr ${idx}`, [null, null, lat, lng], [`0x${trial}`, `0x${idx}`]],
        `Spot ${idx} 🍜`,
      ]);
    }
    const prefix = trial % 3 === 0 ? ")]}'\r\n" : trial % 3 === 1 ? ")]}'\n" : "";
    const listTuple = new Array(13).fill(null);
    listTuple[0] = [listId];
    listTuple[4] = emojiTitle;
    listTuple[8] = rows;
    listTuple[12] = rowCount;
    const raw = Buffer.from(`${prefix}${JSON.stringify([listTuple])}`, "utf8");
    const parsed = parseGoogleMapsEntityListPayload(raw, listId);
    assert.ok(parsed.places.length > 0 && parsed.places.length <= GOOGLE_MAPS_LIST_MAX_ENTRIES);
    assert.equal(hasLoneSurrogate(parsed.title), false, `lone surrogate in title on trial ${trial}`);
    assert.ok(Array.from(parsed.title).length <= 200);
    assert.ok(parsed.places.every((p) => !(p.latitude === 0 && p.longitude === 0)), "Null Island row must be filtered out");
    assert.equal(new Set(parsed.places.map((p) => p.placeKey)).size, parsed.places.length, "placeKeys must be deduplicated");
  }

  // Mismatched listId must always reject as unreadable.
  const mismatchTuple = new Array(13).fill(null);
  mismatchTuple[0] = ["OtherList_9999999"];
  mismatchTuple[4] = "Tokyo Eats";
  mismatchTuple[8] = [[null, [null, null, null, null, "Shibuya", [null, null, 35.66, 139.7], ["0x1", "0x2"]], "Ramen"]];
  mismatchTuple[12] = 1;
  assert.throws(
    () => parseGoogleMapsEntityListPayload(Buffer.from(JSON.stringify([mismatchTuple]), "utf8"), listId),
    GoogleMapsListUnreadableError,
  );
});

// ============================================================================
// P3-04. Screenshot-as-Prompt Magic Bytes, Size Gate & Sanitizer (200 Trials)
// ============================================================================

test("P3-04: screenshotPrompt enforces mime/magic-byte matrix, 3 MiB 413 boundary, and sanitizer bounds across 200 trials", () => {
  const rng = mulberry32(2026120604);
  const jpegBuf = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 0x11)]);
  const pngBuf = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(32, 0x22)]);
  const webpBuf = Buffer.concat([Buffer.from("RIFF"), Buffer.from([0x24, 0, 0, 0]), Buffer.from("WEBP"), Buffer.alloc(24, 0x33)]);
  const gifBuf = Buffer.from("GIF89a0123456789012345");
  const pdfBuf = Buffer.from("%PDF-1.7\n1 0 obj\n<<>>");
  const htmlBuf = Buffer.from("<!doctype html><html><body>hi</body></html>");

  const samples: Array<{ kind: string; buf: Buffer; expectedMime: string | null }> = [
    { kind: "jpeg", buf: jpegBuf, expectedMime: "image/jpeg" },
    { kind: "png", buf: pngBuf, expectedMime: "image/png" },
    { kind: "webp", buf: webpBuf, expectedMime: "image/webp" },
    { kind: "gif", buf: gifBuf, expectedMime: null },
    { kind: "pdf", buf: pdfBuf, expectedMime: null },
    { kind: "html", buf: htmlBuf, expectedMime: null },
  ];
  const mimes = ["image/jpeg", "image/png", "image/webp"] as const;
  for (const sample of samples) {
    for (const mime of mimes) {
      if (sample.expectedMime === mime) {
        const req = normalizeScreenshotCaptureRequest({ imageBase64: sample.buf.toString("base64"), mimeType: mime, locale: "en" });
        assert.equal(req.mimeType, mime);
      } else {
        assert.throws(
          () => normalizeScreenshotCaptureRequest({ imageBase64: sample.buf.toString("base64"), mimeType: mime, locale: "en" }),
          (err: unknown) => err instanceof ScreenshotCaptureInputError && err.statusCode === 400,
          `must reject ${sample.kind} declared as ${mime}`,
        );
      }
    }
  }

  // Exact 3 MiB + 1 byte must fail pre-decode with 413.
  const oversizeB64 = Buffer.alloc(SCREENSHOT_CAPTURE_MAX_IMAGE_BYTES + 1, 0xff).toString("base64");
  assert.throws(
    () => normalizeScreenshotCaptureRequest({ imageBase64: oversizeB64, mimeType: "image/jpeg", locale: "en" }),
    (err: unknown) => err instanceof ScreenshotCaptureInputError && err.statusCode === 413,
  );

  // 200 seeded trials fuzzing sanitizeScreenshotPromptPlan with adversarial fields.
  const partyCandidates = [-5, 0, 2.7, 51, 9999, Number.NaN, 4, null];
  for (let trial = 0; trial < 200; trial += 1) {
    const rawPlaces = Array.from({ length: 12 }, (_, idx) => ({
      name: idx === 0
        ? "restaurant"
        : idx === 1
          ? `Bad https://evil.example/spot-${idx}`
          : `${"🍜".repeat(50)} Place ${idx}`,
      address: `123 Road\u0000\u0007 Taipei ${idx}`,
      city: `Taipei ${"🏙️".repeat(35)}`,
      category: rng() < 0.5 ? "ramen" : "bogus_category",
      confidence: rng() < 0.5 ? "high" : "invalid",
      mustOrderDishes: Array.from({ length: 8 }, (__, d) => (d === 0 ? "https://bad.test/d" : `Dish ${d}`)),
      partySize: partyCandidates[(trial + idx) % partyCandidates.length],
      note: `Note ${"✨".repeat(120)}`,
    }));
    const plan = sanitizeScreenshotPromptPlan(
      {
        intent: rng() < 0.5 ? "dining_plan" : "invalid_intent",
        headline: `${"🍣".repeat(50)} Plan ${trial}`,
        suggestedSteps: Array.from({ length: 7 }, (_, s) => `Step ${s}`),
        places: rawPlaces,
      },
      trial % 2 === 0 ? "zh-Hant" : "en",
      "gemini-2.5-flash",
    );
    assert.ok(plan !== null);
    assert.ok(plan.places.length <= SCREENSHOT_CAPTURE_MAX_PLACES);
    assert.ok(plan.suggestedSteps.length <= 4);
    assert.equal(hasLoneSurrogate(plan.headline), false);
    for (const p of plan.places) {
      assert.equal(hasLoneSurrogate(p.name), false);
      assert.ok(!/https?:\/\//i.test(p.name), "URL-containing place name must be dropped");
      assert.notEqual(p.name.toLowerCase(), "restaurant", "generic place name must be dropped");
      assert.ok(!p.address || !/[\u0000-\u0008]/.test(p.address), "control chars must be stripped");
      assert.ok(!p.city || !hasLoneSurrogate(p.city));
      assert.ok(!p.note || !hasLoneSurrogate(p.note));
      if (p.partySize !== undefined) {
        assert.ok(Number.isInteger(p.partySize) && p.partySize >= 1 && p.partySize <= 50);
      }
      if (p.mustOrderDishes !== undefined) {
        assert.ok(p.mustOrderDishes.length <= 5);
        assert.ok(p.mustOrderDishes.every((d) => !/https?:\/\//i.test(d)));
      }
    }
  }
});

// ============================================================================
// P3-05. Backend G5 Trailing-Dot Photo Sanitizer + /places UUID & Dedup Parity
// ============================================================================

test("P3-05: G5 photo sanitizer strips trailing-dot Google FQDNs (INV-E3A) and /places enforces UUID validation (INV-C3) + PATCH 409 dedup (INV-C4) across 200 trials", async () => {
  const rng = mulberry32(2026120605);
  const googlePhotoVariants = [
    "https://lh3.googleusercontent.com./place-photos/abc123",
    "https://lh5.googleusercontent.com../gps-cs-s/xyz789",
    "https://maps.googleapis.com./maps/api/place/photo?maxwidth=400&photoreference=abc",
    "https://places.googleapis.com./v1/places/ChIJ123/photos/p1/media?key=k",
    "https%3A%2F%2Flh3.googleusercontent.com.%2Fplaces%2FChIJ123%2Fphoto",
    "https%253A%252F%252Flh3.googleusercontent.com.%252Fgps-proxy%252Fabc",
  ];
  for (let trial = 0; trial < 200; trial += 1) {
    const googleUrl = googlePhotoVariants[trial % googlePhotoVariants.length]!;
    assert.equal(isGooglePlacesPhotoURL(googleUrl), true, `G5 must detect Google photo URL: ${googleUrl}`);
    const postSanitized = sanitizePlacePostBody({ name: "Cafe", source_image_url: googleUrl, business_photo_urls: [googleUrl] }, "u-1");
    assert.equal(postSanitized.source_image_url, null);
    assert.equal("business_photo_urls" in postSanitized, false);

    const patchSanitized = sanitizePlacePatchBody({ source_image_url: googleUrl });
    assert.equal(patchSanitized.persist.source_image_url, null);

    // Avatar /a/ URLs and non-Google editorial URLs must still be preserved!
    const safeUrl = rng() < 0.5
      ? `https://lh3.googleusercontent.com./a/avatar-${trial}`
      : `https://cdn.example.com/marketplace/photo/${trial}.jpg`;
    assert.equal(isGooglePlacesPhotoURL(safeUrl), false, `must not false-trip on safe URL: ${safeUrl}`);
    assert.equal(sanitizePlacePostBody({ name: "Cafe", source_image_url: safeUrl }, "u-1").source_image_url, safeUrl);
  }

  // INV-C3: resolveExistingUserGooglePlace survives PG 22P02 on non-UUID IDs cleanly without throwing 500.
  const pg22p02Client = {
    async query(sql: string) {
      if (sql.includes("from places where id = $1")) {
        const err = new Error("invalid input syntax for type uuid") as Error & { code?: string };
        err.code = "22P02";
        throw err;
      }
      return { rows: [] };
    },
  };
  assert.deepEqual(
    await resolveExistingUserGooglePlace(pg22p02Client as never, "user-1", {
      id: "quarter-sheets-pizza-club",
      google_place_id: "ChIJ_quarter_sheets",
    }),
    { kind: "none" },
  );

  // INV-C4: updateSavedPlaceWithinLimit throws DuplicateGooglePlaceError (409) instead of letting PG throw 23505 -> 500.
  const existingOwnedRow = {
    id: "11111111-1111-4111-8111-111111111111",
    user_id: "user-1",
    name: "Existing Cafe",
    google_place_id: "ChIJ_already_owned",
  };
  let rolledBack = false;
  const mockDb = {
    async connect() {
      return {
        async query(sql: string, values?: unknown[]) {
          if (sql === "rollback") {
            rolledBack = true;
            return { rows: [] };
          }
          if (sql === "begin" || sql.startsWith("select pg_advisory_xact_lock")) return { rows: [] };
          if (sql.includes("where id = $1 and user_id = $2 for update")) {
            return { rows: [{ id: "22222222-2222-4222-8222-222222222222", user_id: "user-1", google_place_id: null }] };
          }
          if (sql.includes("select user_id from places where id = $1")) {
            return { rows: [{ user_id: "user-1" }] };
          }
          if (sql.includes("where user_id = $1 and google_place_id = $2")) {
            return { rows: values?.[1] === "ChIJ_already_owned" ? [existingOwnedRow] : [] };
          }
          throw new Error(`Unexpected SQL: ${sql}`);
        },
        release() {},
      };
    },
  };
  await assert.rejects(
    () =>
      updateSavedPlaceWithinLimit(
        mockDb as never,
        "user-1",
        "22222222-2222-4222-8222-222222222222",
        { sql: "update places set google_place_id = $1", values: ["ChIJ_already_owned"], googlePlaceId: "ChIJ_already_owned" },
      ),
    (err: unknown) =>
      err instanceof DuplicateGooglePlaceError
      && err.status === 409
      && err.code === "duplicate_google_place_id"
      && err.existingPlace.id === existingOwnedRow.id,
  );
  assert.equal(rolledBack, true);

  // Verify server.ts guards placeId + rawBody.id with isUuid and coerces non-UUID batch IDs in saveClipListPlaces (INV-C3).
  const serverSource = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const handlePlacesFn = serverSource.slice(
    serverSource.indexOf("async function handlePlaces("),
    serverSource.indexOf("function providerCoordinateFieldError("),
  );
  assert.match(handlePlacesFn, /if \(placeId !== undefined && !isUuid\(placeId\)\)/);
  assert.match(handlePlacesFn, /typeof rawBody\.id !== "string" \|\| !isUuid\(rawBody\.id\.trim\(\)\)/);
  assert.match(handlePlacesFn, /if \(typeof body\.id !== "string" \|\| !isUuid\(body\.id\.trim\(\)\)\) body\.id = randomUUID\(\)/);
});

// ============================================================================
// P3-06. Unified Mainland China Polygon & Border Parity (300+ Points, INV-D2)
// ============================================================================

test("P3-06: all backend China territory classifiers agree 100% across 300+ Shenzhen/Zhuhai/HK/Macau/TW/KR/JP/SE-Asia/India border points", () => {
  const landmarkCases: Array<{ label: string; lat: number; lon: number; expected: boolean }> = [
    // Mainland China — including urban Shenzhen border districts & southern Zhuhai (previously broken!)
    { label: "Beijing Tiananmen", lat: 39.9042, lon: 116.4074, expected: true },
    { label: "Shanghai Bund", lat: 31.2304, lon: 121.4737, expected: true },
    { label: "Guangzhou Tianhe", lat: 23.1291, lon: 113.2644, expected: true },
    { label: "Shenzhen Futian CBD", lat: 22.5431, lon: 114.0579, expected: true },
    { label: "Shenzhen Futian Shuiwei", lat: 22.518, lon: 114.065, expected: true },
    { label: "Shenzhen Nanshan", lat: 22.5333, lon: 113.9304, expected: true },
    { label: "Shenzhen Shekou", lat: 22.482, lon: 113.915, expected: true },
    { label: "Shenzhen Luohu Port", lat: 22.532, lon: 114.1135, expected: true },
    { label: "Shenzhen Wenjindu", lat: 22.542, lon: 114.138, expected: true },
    { label: "Shenzhen Shatoujiao", lat: 22.555, lon: 114.225, expected: true },
    { label: "Zhuhai Gongbei", lat: 22.22, lon: 113.55, expected: true },
    { label: "Zhuhai Xiangzhou", lat: 22.2707, lon: 113.5767, expected: true },
    { label: "Xiamen", lat: 24.4798, lon: 118.0894, expected: true },
    { label: "Chengdu", lat: 30.5728, lon: 104.0668, expected: true },
    { label: "Kunming", lat: 25.0389, lon: 102.7183, expected: true },
    { label: "Sanya Hainan", lat: 18.2528, lon: 109.512, expected: true },
    { label: "Xuwen Leizhou Peninsula", lat: 20.326, lon: 110.175, expected: true },
    { label: "Shidao Rongcheng", lat: 36.89, lon: 122.42, expected: true },
    { label: "Weihai", lat: 37.51, lon: 122.12, expected: true },
    { label: "Qingdao", lat: 36.07, lon: 120.38, expected: true },
    { label: "Dalian", lat: 38.9, lon: 121.6, expected: true },
    { label: "Dandong", lat: 40.0005, lon: 124.3544, expected: true },
    { label: "Harbin", lat: 45.8038, lon: 126.535, expected: true },
    { label: "Urumqi", lat: 43.8256, lon: 87.6168, expected: true },
    // Hong Kong SAR & Macau SAR
    { label: "HK Central", lat: 22.2819, lon: 114.1588, expected: false },
    { label: "HK Tsim Sha Tsui", lat: 22.2988, lon: 114.1722, expected: false },
    { label: "HK Airport", lat: 22.308, lon: 113.9185, expected: false },
    { label: "HK Lok Ma Chau", lat: 22.5136, lon: 114.0655, expected: false },
    { label: "HK Sha Tau Kok", lat: 22.55, lon: 114.22, expected: false },
    { label: "Macau Ruins of St Paul", lat: 22.1977, lon: 113.5408, expected: false },
    { label: "Macau Cotai", lat: 22.148, lon: 113.562, expected: false },
    // Taiwan / Kinmen / Matsu
    { label: "Taipei 101", lat: 25.033, lon: 121.5654, expected: false },
    { label: "Kaohsiung", lat: 22.6273, lon: 120.3014, expected: false },
    { label: "Kinmen", lat: 24.4367, lon: 118.3186, expected: false },
    { label: "Matsu", lat: 26.1506, lon: 119.9289, expected: false },
    // Foreign cities inside outer China box (INV-D2 counterexamples!)
    { label: "Seoul", lat: 37.5665, lon: 126.978, expected: false },
    { label: "Busan", lat: 35.1796, lon: 129.0756, expected: false },
    { label: "Jeju", lat: 33.4996, lon: 126.5312, expected: false },
    { label: "Fukuoka", lat: 33.5902, lon: 130.4017, expected: false },
    { label: "Okinawa Naha", lat: 26.2124, lon: 127.6809, expected: false },
    { label: "Tokyo", lat: 35.6762, lon: 139.6503, expected: false },
    { label: "Hanoi", lat: 21.0285, lon: 105.8542, expected: false },
    { label: "Chiang Mai", lat: 18.7883, lon: 98.9853, expected: false },
    { label: "New Delhi", lat: 28.6139, lon: 77.209, expected: false },
    { label: "Kathmandu", lat: 27.7172, lon: 85.324, expected: false },
    { label: "Ulaanbaatar", lat: 47.8864, lon: 106.9057, expected: false },
  ];

  for (const c of landmarkCases) {
    const a = isInsideMainlandChinaTerritory(c.lat, c.lon);
    const b = isInsideMainlandChinaBoundary(c.lat, c.lon);
    const d = isInsideMainlandChinaCoords(c.lat, c.lon);
    const e = isInsideMainlandChinaAssistantCoords(c.lat, c.lon);
    assert.equal(a, c.expected, `${c.label} (${c.lat}, ${c.lon}) expected ${c.expected}`);
    assert.equal(b, a, `publicDiscovery diverged on ${c.label}`);
    assert.equal(d, a, `placePhotoProxy diverged on ${c.label}`);
    assert.equal(e, a, `assistantQuery diverged on ${c.label}`);
  }

  // 300 seeded coordinates across East/South/SE Asia: all 4 backend entrypoints MUST agree 100%.
  const rng = mulberry32(2026120606);
  for (let i = 0; i < 300; i += 1) {
    const lat = 15.0 + rng() * 40.0;
    const lon = 72.0 + rng() * 68.0;
    const canonical = isInsideMainlandChinaTerritory(lat, lon);
    assert.equal(isInsideMainlandChinaBoundary(lat, lon), canonical);
    assert.equal(isInsideMainlandChinaCoords(lat, lon), canonical);
    assert.equal(isInsideMainlandChinaAssistantCoords(lat, lon), canonical);
  }
});
