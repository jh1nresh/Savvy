import { createHash } from "node:crypto";
import type { Pool } from "pg";
import { AnalysisControlError } from "./analysisUsage.js";
import {
  normalizePlaceMatchText,
  type CanonicalPlaceDetailResponse,
  type CanonicalSocialPlacesStore,
} from "./canonicalSocialPlaces.js";
import { resolveChinaPlace, type ChinaPlaceMatch, type ChinaPlaceResolverConfig } from "./chinaPlaceResolver.js";
import { canonicalSourceURL } from "./linkPlaceIntelligence.js";
import type { SemanticExtractionCache, SemanticMapPlace } from "./socialSemanticExtraction.js";

type Queryable = Pick<Pool, "query">;

const HEX_64 = /^[a-f0-9]{64}$/;
const PUBLIC_CACHE_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days
const PUBLIC_CACHE_MAX_BYTES = 64_000;
const PUBLIC_CACHE_MAX_MEM_ENTRIES = 1_000;
const BURST_CACHE_TTL_MS = 15 * 60 * 1000; // 15 min ephemeral in-memory dedup
const BURST_CACHE_MAX_ENTRIES = 1_000;

const sha256 = (value: string): string => createHash("sha256").update(value).digest("hex");

function isUndefinedTableError(error: unknown): boolean {
  return (
    typeof error === "object"
    && error !== null
    && (error as { code?: unknown }).code === "42P01"
  );
}

// Single-pass compiled regexes for O(1) routing (replaces ~100 linear `.includes()` scans per query).
const NON_MAINLAND_RE =
  /taipei|taiwan|taichung|kaohsiung|tainan|hsinchu|keelung|hualien|yilan|台北|臺北|台灣|臺灣|新北|桃園|台中|臺中|台南|臺南|高雄|新竹|基隆|花蓮|宜蘭|hong\s?kong|macau|macao|香港|澳門|澳门|tokyo|osaka|kyoto|fukuoka|japan|seoul|busan|korea|東京|大阪|京都|福岡|日本|首爾|釜山|韓國/i;

const MAINLAND_CHINA_RE =
  /shanghai|上海|浦东|浦東|静安|靜安|黄浦|黃浦|徐汇|徐匯|长宁|長寧|武康路|beijing|北京|朝阳|朝陽|三里屯|王府井|东城|東城|西城|海淀|shenzhen|深圳|福田|南山|罗湖|羅湖|guangzhou|广州|廣州|天河|越秀|荔湾|荔灣|chengdu|成都|锦江|錦江|春熙路|太古里|hangzhou|杭州|西湖|拱墅|suzhou|苏州|蘇州|姑苏|姑蘇|chongqing|重庆|重慶|解放碑|渝中|nanjing|南京|秦淮|夫子庙|夫子廟|wuhan|武汉|武漢|汉口|漢口|xi'?an|西安|回民街|雁塔|xiamen|厦门|廈門|思明|鼓浪屿|鼓浪嶼|harbin|哈尔滨|哈爾濱|中央大街|changsha|长沙|長沙|五一广场|五一廣場|qingdao|青岛|青島|\bmainland\s+china\b|中国大陆|中國大陸/i;

const CATALOG_CITY_PATTERNS: ReadonlyArray<{ city: string; re: RegExp }> = [
  { city: "taipei", re: /taipei|台北|臺北|大安區|中山區|信義區|松山區|萬華區|中正區|士林區|大同區|內湖區|文山區|北投區|南港區/i },
  { city: "new_taipei", re: /new\s+taipei|新北|板橋|三重|永和|中和|新莊|淡水/i },
  { city: "taichung", re: /taichung|台中|臺中/i },
  { city: "tainan", re: /tainan|台南|臺南/i },
  { city: "kaohsiung", re: /kaohsiung|高雄/i },
  { city: "tokyo", re: /tokyo|東京|shinjuku|shibuya|ginza|tsukiji|新宿|澀谷|銀座|淺草/i },
  { city: "osaka", re: /osaka|大阪|namba|umeda|難波|梅田/i },
  { city: "kyoto", re: /kyoto|京都/i },
  { city: "seoul", re: /seoul|首爾|首尔|hongdae|gangnam|弘大|明洞|江南/i },
  { city: "busan", re: /busan|釜山|haeundae|海雲台/i },
  { city: "shanghai", re: /shanghai|上海|浦东|浦東|静安|靜安|黄浦|黃浦|徐汇|徐匯|长宁|長寧|武康路/i },
  { city: "beijing", re: /beijing|北京|朝阳|朝陽|三里屯|王府井|东城|東城|西城|海淀/i },
  { city: "shenzhen", re: /shenzhen|深圳|福田|南山|罗湖|羅湖/i },
  { city: "guangzhou", re: /guangzhou|广州|廣州|天河|越秀|荔湾|荔灣/i },
  { city: "chengdu", re: /chengdu|成都|锦江|錦江|春熙路|太古里/i },
  { city: "hangzhou", re: /hangzhou|杭州|西湖|拱墅/i },
  { city: "suzhou", re: /suzhou|苏州|蘇州|姑苏|姑蘇/i },
  { city: "chongqing", re: /chongqing|重庆|重慶|解放碑|渝中/i },
  { city: "nanjing", re: /nanjing|南京|秦淮|夫子庙|夫子廟/i },
  { city: "wuhan", re: /wuhan|武汉|武漢|汉口|漢口/i },
  { city: "xian", re: /xi'?an|西安|回民街|雁塔/i },
  { city: "xiamen", re: /xiamen|厦门|廈門|思明|鼓浪屿|鼓浪嶼/i },
  { city: "harbin", re: /harbin|哈尔滨|哈爾濱|中央大街/i },
  { city: "changsha", re: /changsha|长沙|長沙|五一广场|五一廣場/i },
  { city: "qingdao", re: /qingdao|青岛|青島/i },
];

export function isMainlandChinaQuery(query: string): boolean {
  return !NON_MAINLAND_RE.test(query) && MAINLAND_CHINA_RE.test(query);
}

export function detectQueryCityHint(query: string): string | undefined {
  for (const entry of CATALOG_CITY_PATTERNS) {
    if (entry.re.test(query)) return entry.city;
  }
  return undefined;
}

function lruSet<V>(map: Map<string, V>, key: string, value: V, maxEntries: number): void {
  if (map.has(key)) map.delete(key);
  map.set(key, value);
  while (map.size > maxEntries) {
    const oldest = map.keys().next().value;
    if (oldest === undefined) break;
    map.delete(oldest);
  }
}

function parseAndSerializeExtraction(raw: unknown): { parsed: unknown; serialized: string } | undefined {
  let parsed: unknown;
  let serialized: string;
  try {
    if (typeof raw === "string") {
      if (Buffer.byteLength(raw, "utf8") > PUBLIC_CACHE_MAX_BYTES) return undefined;
      parsed = JSON.parse(raw);
      serialized = raw;
    } else {
      parsed = raw;
      serialized = JSON.stringify(raw);
      if (!serialized || Buffer.byteLength(serialized, "utf8") > PUBLIC_CACHE_MAX_BYTES) return undefined;
    }
  } catch {
    return undefined;
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return undefined;
  if (!Array.isArray((parsed as { venues?: unknown }).venues)) return undefined;
  return { parsed, serialized };
}

export interface PublicUrlExtractionCacheOptions {
  pool?: Queryable;
  ttlMs?: number;
  maxMemEntries?: number;
  now?: () => number;
}

/**
 * L0 Cross-User Public Social URL Extraction Cache (30-day TTL).
 *
 * Privacy invariant:
 *   - Requires BOTH a verified public social URL (`canonicalSourceURL`) AND an exact
 *     64-hex `inputKey` (which hashes model + full prompt text).
 *   - Two users hit the same entry ONLY when they share the exact same public URL
 *     and identical fetched public post text. Private notes / non-URL text never cross.
 *   - Gracefully falls back to bounded in-memory LRU if the optional DB table does not exist.
 */
export class PublicUrlExtractionCache {
  private readonly pool?: Queryable;
  private readonly ttlMs: number;
  private readonly maxMemEntries: number;
  private readonly now: () => number;
  private readonly mem = new Map<string, { serialized: string; expiresAtMs: number }>();
  private dbTableMissing = false;

  constructor(options: PublicUrlExtractionCacheOptions = {}) {
    this.pool = options.pool;
    this.ttlMs = Math.max(60_000, options.ttlMs ?? PUBLIC_CACHE_TTL_MS);
    this.maxMemEntries = Math.max(16, options.maxMemEntries ?? PUBLIC_CACHE_MAX_MEM_ENTRIES);
    this.now = options.now ?? (() => Date.now());
  }

  async load(sourceUrl: unknown, inputKey: string): Promise<unknown | undefined> {
    const canonical = canonicalSourceURL(sourceUrl);
    if (!canonical || !HEX_64.test(inputKey)) return undefined;
    const sourceKey = sha256(canonical);
    const ck = `${sourceKey}:${inputKey}`;
    const nowMs = this.now();

    const memHit = this.mem.get(ck);
    if (memHit) {
      if (memHit.expiresAtMs > nowMs) {
        lruSet(this.mem, ck, memHit, this.maxMemEntries);
        return JSON.parse(memHit.serialized);
      }
      this.mem.delete(ck);
    }

    if (!this.pool || this.dbTableMissing) return undefined;
    try {
      const { rows } = await this.pool.query(
        `select extracted, extract(epoch from expires_at) * 1000 as expires_ms
         from public_url_extraction_cache
         where source_key = $1 and input_key = $2 and expires_at > clock_timestamp()`,
        [sourceKey, inputKey],
      );
      const row = rows[0];
      if (!row || row.extracted === undefined) return undefined;
      const serialized = JSON.stringify(row.extracted);
      const expiresAtMs = Number(row.expires_ms) || nowMs + this.ttlMs;
      lruSet(this.mem, ck, { serialized, expiresAtMs }, this.maxMemEntries);
      return JSON.parse(serialized);
    } catch (error) {
      if (isUndefinedTableError(error)) this.dbTableMissing = true;
      return undefined;
    }
  }

  async save(sourceUrl: unknown, inputKey: string, raw: unknown): Promise<void> {
    const canonical = canonicalSourceURL(sourceUrl);
    if (!canonical || !HEX_64.test(inputKey)) return;
    const validated = parseAndSerializeExtraction(raw);
    if (!validated) return;
    const sourceKey = sha256(canonical);
    const ck = `${sourceKey}:${inputKey}`;
    const expiresAtMs = this.now() + this.ttlMs;

    lruSet(this.mem, ck, { serialized: validated.serialized, expiresAtMs }, this.maxMemEntries);

    if (!this.pool || this.dbTableMissing) return;
    try {
      const ttlSeconds = Math.floor(this.ttlMs / 1000);
      await this.pool.query(
        `insert into public_url_extraction_cache(source_key, input_key, extracted, expires_at)
         values($1, $2, $3::jsonb, clock_timestamp() + ($4 || ' seconds')::interval)
         on conflict(source_key, input_key) do update set
           extracted = excluded.extracted,
           expires_at = excluded.expires_at,
           created_at = clock_timestamp()`,
        [sourceKey, inputKey, validated.serialized, String(ttlSeconds)],
      );
    } catch (error) {
      if (isUndefinedTableError(error)) this.dbTableMissing = true;
    }
  }
}

export interface LayeredExtractionCacheStats {
  ownerHits: number;
  l0PublicHits: number;
  misses: number;
  saves: number;
}

/**
 * Composes owner-private cache with L0 cross-user public URL cache without
 * modifying or weakening owner-private isolation.
 */
export function composeLayeredExtractionCache(options: {
  ownerCache: SemanticExtractionCache;
  publicCache: PublicUrlExtractionCache;
  sourceUrl: unknown;
  stats?: LayeredExtractionCacheStats;
}): SemanticExtractionCache {
  const { ownerCache, publicCache, sourceUrl, stats } = options;
  return {
    load: async (key: string) => {
      const own = await ownerCache.load(key);
      if (own !== undefined) {
        if (stats) stats.ownerHits += 1;
        return own;
      }
      const shared = await publicCache.load(sourceUrl, key);
      if (shared !== undefined) {
        if (stats) stats.l0PublicHits += 1;
        try {
          await ownerCache.save(key, shared);
        } catch {
          /* best effort */
        }
        return shared;
      }
      if (stats) stats.misses += 1;
      return undefined;
    },
    save: async (key: string, raw: unknown) => {
      if (stats) stats.saves += 1;
      await ownerCache.save(key, raw);
      try {
        await publicCache.save(sourceUrl, key, raw);
      } catch {
        /* public cache errors must never break owner analysis */
      }
    },
  };
}

export interface PlaceSearchWaterfallStats {
  l1CatalogHits: number;
  l1ChinaAmapHits: number;
  l1BurstCacheHits: number;
  l1InFlightCoalesced: number;
  l3GooglePlacesCalls: number;
}

export interface CostOptimizedPlaceSearchOptions {
  canonicalStore?: Pick<CanonicalSocialPlacesStore, "matchPlace">;
  chinaResolver?: (query: string) => Promise<ChinaPlaceMatch[]>;
  chinaConfig?: ChinaPlaceResolverConfig;
  googleSearch: (query: string) => Promise<SemanticMapPlace[]>;
  burstCacheTtlMs?: number;
  burstCacheMaxEntries?: number;
  now?: () => number;
  stats?: PlaceSearchWaterfallStats;
}

const STREET_NUM_RE = /(?<!\d)(\d{1,5})\s*(?:號|号)/g;
const BRANCH_TOKEN_RE = /([\u4E00-\u9FFF]{1,6}(?:店|分店|總店|总店|本店|門市|门店))/g;
// Strips trailing explicit address clauses while preserving multi-word Latin or CJK brand names.
const TRAILING_ADDRESS_RE =
  /\s+(?:(?:\d{3,5})?(?:台|臺)?(?:北|中|南|東|西|新北|桃園|高雄|上海|北京|深圳|廣州|成都|杭州)[^\s]*|\d{1,5}\s*(?:號|号).*|no\.?\s*\d+.*|[^\s]{1,8}(?:區|区|路|街|大道|段|巷|弄).*)$/i;

function hasExactDoorNumber(address: string, num: string): boolean {
  const escaped = num.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  // Exact digit-bounded match: "10" MUST NOT match "105" or "210".
  return new RegExp(`(?<!\\d)${escaped}(?!\\d)`).test(address);
}

export function extractPrimaryVenueName(query: string): string {
  const trimmed = query.trim();
  const stripped = trimmed.replace(TRAILING_ADDRESS_RE, "").trim();
  if (stripped.length >= 2 && stripped !== trimmed) return stripped;
  return trimmed;
}

export function catalogMatchSupportsQuery(
  query: string,
  detail: CanonicalPlaceDetailResponse,
): boolean {
  const place = detail.place;
  const lat = place.canonical_wgs84?.lat;
  const lng = place.canonical_wgs84?.lng;
  if (
    typeof lat !== "number"
    || typeof lng !== "number"
    || !Number.isFinite(lat)
    || !Number.isFinite(lng)
    || (lat === 0 && lng === 0)
  ) {
    return false;
  }
  const address = (place.address ?? "").trim();
  const name = (place.canonical_name ?? "").trim();
  if (!name || !address) return false;

  // City invariant: if query names an explicit city, catalog place must belong to that city.
  const cityHint = detectQueryCityHint(query);
  if (cityHint && place.city && place.city.toLowerCase() !== cityHint) {
    return false;
  }

  const normQuery = normalizePlaceMatchText(query);
  const normName = normalizePlaceMatchText(name);
  const localizedValues = [
    place.localized_names?.zh_hant,
    place.localized_names?.zh_hans,
    place.localized_names?.en,
  ]
    .filter((v): v is string => typeof v === "string" && v.trim().length > 0)
    .map((v) => normalizePlaceMatchText(v))
    .filter((v) => v.length >= 2);
  const aliases = [
    ...localizedValues,
    ...(place.aliases ?? []).map((a) => normalizePlaceMatchText(a)).filter((a) => a.length >= 2),
  ];
  const nameMatched =
    (normName.length >= 2 && normQuery.includes(normName))
    || aliases.some((alias) => normQuery.includes(alias));
  if (!nameMatched) return false;

  const combinedPlaceNorm = normalizePlaceMatchText(`${name} ${address} ${place.district ?? ""} ${place.city ?? ""}`);

  // Door-number invariant: exact digit-bounded match (prevents "10號" falsely matching "105號").
  for (const m of query.matchAll(STREET_NUM_RE)) {
    const num = m[1];
    if (num && !hasExactDoorNumber(address, num)) {
      return false;
    }
  }

  // Branch invariant: every explicit branch qualifier in query must appear in catalog name/address.
  for (const m of query.matchAll(BRANCH_TOKEN_RE)) {
    const branchNorm = normalizePlaceMatchText(m[1]);
    if (branchNorm && !combinedPlaceNorm.includes(branchNorm)) {
      return false;
    }
  }

  return true;
}

function canonicalDetailToSemanticPlace(detail: CanonicalPlaceDetailResponse): SemanticMapPlace {
  const place = detail.place;
  const id =
    place.external_refs?.google_place_id?.trim()
    || place.external_refs?.amap_id?.trim()
    || place.savvy_place_id;
  return {
    id,
    name: place.canonical_name,
    address: place.address ?? "",
    latitude: place.canonical_wgs84.lat,
    longitude: place.canonical_wgs84.lng,
    ...(place.category ? { types: [place.category] } : {}),
  };
}

function chinaMatchToSemanticPlace(match: ChinaPlaceMatch): SemanticMapPlace {
  return {
    id: match.id,
    name: match.name,
    address: match.address,
    latitude: match.latitude,
    longitude: match.longitude,
    ...(match.types?.length ? { types: match.types } : {}),
  };
}

/**
 * L1 + L3 Cost-Optimized Place Search Waterfall:
 *   L1c. Short-lived (15 min) ephemeral in-memory burst dedup + concurrent stampede coalescing ($0.00)
 *   L1a. Savvy 50K Canonical Place Catalog ($0.00) with strict city/branch/door-number guards
 *   L1b. Mainland China Amap Resolver ($0.005, 6x cheaper than Google Places + GCJ-02 accurate)
 *   L3.  Fallback to Google Places Text Search ($0.032)
 */
export function createCostOptimizedPlaceSearch(
  options: CostOptimizedPlaceSearchOptions,
): (query: string) => Promise<SemanticMapPlace[]> {
  const {
    canonicalStore,
    chinaResolver,
    chinaConfig,
    googleSearch,
    stats,
  } = options;
  const burstTtlMs = Math.max(10_000, options.burstCacheTtlMs ?? BURST_CACHE_TTL_MS);
  const burstMaxEntries = Math.max(16, options.burstCacheMaxEntries ?? BURST_CACHE_MAX_ENTRIES);
  const now = options.now ?? (() => Date.now());
  const burstCache = new Map<string, { places: SemanticMapPlace[]; expiresAtMs: number }>();
  const inFlight = new Map<string, Promise<SemanticMapPlace[]>>();

  const defaultChinaResolver = async (query: string): Promise<ChinaPlaceMatch[]> => {
    const hasKey = Boolean(
      chinaConfig?.internationalApiKey?.trim()
      || chinaConfig?.domesticApiKey?.trim()
      || process.env.AMAP_INTERNATIONAL_API_KEY?.trim()
      || process.env.AMAP_API_KEY?.trim()
      || process.env.AMAP_WEB_SERVICE_KEY?.trim(),
    );
    if (!hasKey) return [];
    const res = await resolveChinaPlace({ query, provider: "china" }, chinaConfig ?? {});
    return res.matches;
  };

  const resolveUncached = async (cleanQuery: string, burstKey: string): Promise<SemanticMapPlace[]> => {
    const nowMs = now();

    // L1a: Savvy 50K Canonical Place Catalog ($0.00)
    if (canonicalStore) {
      try {
        const cityHint = detectQueryCityHint(cleanQuery);
        const primaryName = extractPrimaryVenueName(cleanQuery);
        let detail = await canonicalStore.matchPlace({ name: cleanQuery, ...(cityHint ? { city: cityHint } : {}) });
        if (!detail && primaryName !== cleanQuery) {
          detail = await canonicalStore.matchPlace({ name: primaryName, ...(cityHint ? { city: cityHint } : {}) });
        }
        if (detail && catalogMatchSupportsQuery(cleanQuery, detail)) {
          const hit = [canonicalDetailToSemanticPlace(detail)];
          lruSet(burstCache, burstKey, { places: hit, expiresAtMs: nowMs + burstTtlMs }, burstMaxEntries);
          if (stats) stats.l1CatalogHits += 1;
          return hit;
        }
      } catch (error) {
        if (error instanceof AnalysisControlError) throw error;
        /* catalog unavailability must never break live place resolution */
      }
    }

    // L1b: Mainland China -> Amap ($0.005) before Google Places ($0.032)
    if (isMainlandChinaQuery(cleanQuery)) {
      try {
        const resolver = chinaResolver ?? defaultChinaResolver;
        const chinaMatches = await resolver(cleanQuery);
        const mapped = chinaMatches
          .map(chinaMatchToSemanticPlace)
          .filter((p) => Boolean(p.id && p.name && Number.isFinite(p.latitude) && Number.isFinite(p.longitude)));
        if (mapped.length > 0) {
          lruSet(burstCache, burstKey, { places: mapped, expiresAtMs: nowMs + burstTtlMs }, burstMaxEntries);
          if (stats) stats.l1ChinaAmapHits += 1;
          return mapped;
        }
      } catch (error) {
        // Budget / usage authorization errors MUST propagate, never fall through to $0.032 Google Places!
        if (error instanceof AnalysisControlError) throw error;
      }
    }

    // L3: Google Places fallback ($0.032)
    if (stats) stats.l3GooglePlacesCalls += 1;
    const places = await googleSearch(cleanQuery);
    if (Array.isArray(places) && places.length > 0) {
      lruSet(burstCache, burstKey, { places: structuredClone(places), expiresAtMs: now() + burstTtlMs }, burstMaxEntries);
    }
    return places;
  };

  return async (query: string): Promise<SemanticMapPlace[]> => {
    const cleanQuery = query.trim();
    if (!cleanQuery) return [];

    const burstKey = normalizePlaceMatchText(cleanQuery);
    const nowMs = now();
    const cached = burstCache.get(burstKey);
    if (cached) {
      if (cached.expiresAtMs > nowMs) {
        lruSet(burstCache, burstKey, cached, burstMaxEntries);
        if (stats) stats.l1BurstCacheHits += 1;
        return structuredClone(cached.places);
      }
      burstCache.delete(burstKey);
    }

    const existingFlight = inFlight.get(burstKey);
    if (existingFlight) {
      if (stats) stats.l1InFlightCoalesced += 1;
      return structuredClone(await existingFlight);
    }

    const flight = resolveUncached(cleanQuery, burstKey).finally(() => {
      inFlight.delete(burstKey);
    });
    inFlight.set(burstKey, flight);
    return structuredClone(await flight);
  };
}
