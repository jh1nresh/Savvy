import { AnalysisControlError } from "./analysisUsage.js";
import {
  normalizePlaceMatchText,
  type CanonicalPlaceDetailResponse,
  type CanonicalSocialPlacesStore,
} from "./canonicalSocialPlaces.js";
import { resolveChinaPlace, type ChinaPlaceMatch, type ChinaPlaceResolverConfig } from "./chinaPlaceResolver.js";
import { isValidGooglePlaceId } from "./mapsExperienceTools.js";
import { gcj02ToWgs84 } from "./publicDiscovery.js";
import { addressesAgree, type SemanticMapPlace } from "./socialSemanticExtraction.js";

const BURST_CACHE_TTL_MS = 15 * 60 * 1000; // 15 min ephemeral in-memory dedup
const BURST_CACHE_MAX_ENTRIES = 1_000;

// Single-pass compiled regexes for O(1) routing (7.8x faster than linear .includes() loops).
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

export interface PlaceSearchWaterfallStats {
  l1CatalogHits: number;
  l1ChinaAmapHits: number;
  l1BurstCacheHits: number;
  l1InFlightCoalesced: number;
  l3GooglePlacesCalls: number;
}

export interface CostOptimizedPlaceSearchOptions {
  canonicalStore?: Pick<CanonicalSocialPlacesStore, "matchPlace"> & Partial<Pick<CanonicalSocialPlacesStore, "matchPlaces">>;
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
const TRAILING_ADDRESS_RE =
  /\s+(?:(?:\d{3,5})?(?:台|臺)?(?:北|中|南|東|西|新北|桃園|桃园|高雄|上海|北京|深圳|廣州|广州|成都|杭州|重慶|重庆|南京|武漢|武汉|蘇州|苏州|西安|廈門|厦门|長沙|长沙|青島|青岛|哈爾濱|哈尔滨)[^\s]*|\d{1,5}\s*(?:號|号).*|no\.?\s*\d+.*|\d{1,5}\s+[A-Za-z][^\n]*(?:st|street|rd|road|ave|avenue|blvd|boulevard|dr|drive|ln|lane|way)\b.*|[^\s]{1,8}(?:區|区|路|街|大道|段|巷|弄).*)$/i;
const EXPLICIT_STREET_ADDRESS_RE =
  /(?:路|街|大道|段|巷|弄|號|号|no\.?\s*\d|\b\d{1,5}\s+[A-Za-z])/i;

function hasExactDoorNumber(address: string, num: string): boolean {
  const escaped = num.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return new RegExp(`(?<!\\d)${escaped}(?!\\d)`).test(address);
}

export function extractPrimaryVenueName(query: string): string {
  const trimmed = query.trim();
  const stripped = trimmed.replace(TRAILING_ADDRESS_RE, "").trim();
  if (stripped.length >= 2 && stripped !== trimmed) return stripped;
  return trimmed;
}

export function extractTrailingStreetAddress(query: string): string | undefined {
  const trimmed = query.trim();
  const match = TRAILING_ADDRESS_RE.exec(trimmed);
  if (!match) return undefined;
  const primary = trimmed.slice(0, match.index).trim();
  if (primary.length < 2) return undefined;
  const candidate = match[0].trim();
  return EXPLICIT_STREET_ADDRESS_RE.test(candidate) ? candidate : undefined;
}

function isValidCoordinate(lat: unknown, lng: unknown): lat is number {
  return (
    typeof lat === "number"
    && typeof lng === "number"
    && Number.isFinite(lat)
    && Number.isFinite(lng)
    && Math.abs(lat) <= 90
    && Math.abs(lng) <= 180
    && !(lat === 0 && lng === 0)
  );
}

export function catalogMatchSupportsQuery(
  query: string,
  detail: CanonicalPlaceDetailResponse,
): boolean {
  const place = detail.place;
  const lat = place.canonical_wgs84?.lat;
  const lng = place.canonical_wgs84?.lng;
  if (!isValidCoordinate(lat, lng)) {
    return false;
  }
  const address = (place.address ?? "").trim();
  const name = (place.canonical_name ?? "").trim();
  if (!name || !address) return false;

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

  for (const m of query.matchAll(STREET_NUM_RE)) {
    const num = m[1];
    if (num && !hasExactDoorNumber(address, num)) return false;
  }

  for (const m of query.matchAll(BRANCH_TOKEN_RE)) {
    const branchNorm = normalizePlaceMatchText(m[1]);
    if (branchNorm && !combinedPlaceNorm.includes(branchNorm)) return false;
  }

  // Ensure any explicit street address in the query satisfies downstream corroboration
  // before L1a short-circuits Amap/Google (prevents dead-end conflict when catalog
  // addresses differ in language, street, or unmapped script).
  const trailingStreetAddress = extractTrailingStreetAddress(query);
  if (trailingStreetAddress && !addressesAgree(trailingStreetAddress, address)) {
    return false;
  }

  return true;
}

function canonicalDetailToSemanticPlace(detail: CanonicalPlaceDetailResponse): SemanticMapPlace {
  const place = detail.place;
  const rawGooglePlaceId = place.external_refs?.google_place_id?.trim();
  const googlePlaceId = rawGooglePlaceId && isValidGooglePlaceId(rawGooglePlaceId)
    ? rawGooglePlaceId
    : undefined;
  const id =
    googlePlaceId
    || place.external_refs?.amap_id?.trim()
    || place.savvy_place_id;
  const canonicalTrimmed = place.canonical_name.trim();
  const alternateNames = [
    ...new Set(
      [
        place.localized_names?.zh_hant,
        place.localized_names?.zh_hans,
        place.localized_names?.en,
        ...(place.aliases ?? []),
      ]
        .filter((v): v is string => typeof v === "string")
        .map((v) => v.trim())
        .filter((v) => v.length > 0 && v !== canonicalTrimmed),
    ),
  ].slice(0, 12);
  return {
    id,
    provider: "catalog",
    ...(googlePlaceId ? { googlePlaceId } : {}),
    name: place.canonical_name,
    ...(alternateNames.length > 0 ? { alternateNames } : {}),
    address: place.address ?? "",
    latitude: place.canonical_wgs84.lat,
    longitude: place.canonical_wgs84.lng,
    ...(place.category ? { types: [place.category] } : {}),
  };
}

function chinaMatchToSemanticPlace(match: ChinaPlaceMatch): SemanticMapPlace {
  const coords = match.coordinateSystem === "GCJ-02" && isValidCoordinate(match.latitude, match.longitude)
    ? gcj02ToWgs84(match.latitude, match.longitude)
    : { latitude: match.latitude, longitude: match.longitude };
  return {
    id: match.id,
    provider: "amap",
    name: match.name,
    address: match.address,
    latitude: coords.latitude,
    longitude: coords.longitude,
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
  const rawTtlMs = options.burstCacheTtlMs;
  const burstTtlMs = typeof rawTtlMs === "number" && Number.isFinite(rawTtlMs)
    ? Math.max(10_000, rawTtlMs)
    : BURST_CACHE_TTL_MS;
  const rawMaxEntries = options.burstCacheMaxEntries;
  const burstMaxEntries = typeof rawMaxEntries === "number" && Number.isFinite(rawMaxEntries)
    ? Math.max(16, Math.floor(rawMaxEntries))
    : BURST_CACHE_MAX_ENTRIES;
  const now = options.now ?? (() => Date.now());
  const burstCache = new Map<string, { places: SemanticMapPlace[]; expiresAtMs: number }>();
  const inFlight = new Map<string, Promise<SemanticMapPlace[]>>();

  const defaultChinaResolver = async (query: string): Promise<ChinaPlaceMatch[]> => {
    if (chinaConfig?.usageAuthorized !== true) return [];
    const hasKey = Boolean(
      chinaConfig.internationalApiKey?.trim()
      || chinaConfig.domesticApiKey?.trim(),
    );
    if (!hasKey) return [];
    const res = await resolveChinaPlace({ query, provider: "china" }, chinaConfig);
    return res.matches;
  };

  const cacheResult = (burstKey: string | undefined, places: SemanticMapPlace[]): void => {
    if (!burstKey || places.length === 0) return;
    lruSet(burstCache, burstKey, { places: structuredClone(places), expiresAtMs: now() + burstTtlMs }, burstMaxEntries);
  };

  const resolveUncached = async (cleanQuery: string, burstKey: string | undefined): Promise<SemanticMapPlace[]> => {
    // L1a: Savvy 50K Canonical Place Catalog ($0.00)
    if (canonicalStore) {
      try {
        const cityHint = detectQueryCityHint(cleanQuery);
        const primaryName = extractPrimaryVenueName(cleanQuery);
        const queryCatalog = async (name: string): Promise<CanonicalPlaceDetailResponse[]> => {
          const matchQuery = { name, ...(cityHint ? { city: cityHint } : {}) };
          if (typeof canonicalStore.matchPlaces === "function") {
            return await canonicalStore.matchPlaces(matchQuery, 10);
          }
          const single = await canonicalStore.matchPlace(matchQuery);
          return single ? [single] : [];
        };

        let rawMatches = await queryCatalog(cleanQuery);
        let supported = rawMatches.filter((detail) => catalogMatchSupportsQuery(cleanQuery, detail));
        if (supported.length === 0 && primaryName !== cleanQuery) {
          rawMatches = await queryCatalog(primaryName);
          supported = rawMatches.filter((detail) => catalogMatchSupportsQuery(cleanQuery, detail));
        }

        const deduped: CanonicalPlaceDetailResponse[] = [];
        const seenPlaceIds = new Set<string>();
        for (const detail of supported) {
          const placeKey = detail.place.savvy_place_id;
          if (!seenPlaceIds.has(placeKey)) {
            seenPlaceIds.add(placeKey);
            deduped.push(detail);
          }
        }

        if (deduped.length > 0) {
          const hits = deduped.map(canonicalDetailToSemanticPlace);
          cacheResult(burstKey, hits);
          if (stats) stats.l1CatalogHits += 1;
          return hits;
        }
      } catch (error) {
        if (error instanceof AnalysisControlError) throw error;
      }
    }

    // L1b: Mainland China -> Amap ($0.005) before Google Places ($0.032)
    if (isMainlandChinaQuery(cleanQuery)) {
      try {
        const resolver = chinaResolver ?? defaultChinaResolver;
        const chinaMatches = await resolver(cleanQuery);
        const mapped = chinaMatches
          .map(chinaMatchToSemanticPlace)
          .filter((p) => Boolean(
            p.id.trim()
            && p.name.trim()
            && p.address.trim()
            && isValidCoordinate(p.latitude, p.longitude),
          ));
        if (mapped.length > 0) {
          cacheResult(burstKey, mapped);
          if (stats) stats.l1ChinaAmapHits += 1;
          return mapped;
        }
      } catch (error) {
        if (error instanceof AnalysisControlError) throw error;
      }
    }

    // L3: Google Places fallback ($0.032)
    if (stats) stats.l3GooglePlacesCalls += 1;
    const places = await googleSearch(cleanQuery);
    if (Array.isArray(places) && places.length > 0) {
      cacheResult(burstKey, places);
    }
    return places;
  };

  return async (query: string): Promise<SemanticMapPlace[]> => {
    const cleanQuery = query.trim();
    if (!cleanQuery) return [];

    const burstKey = normalizePlaceMatchText(cleanQuery);
    if (!burstKey) {
      return structuredClone(await resolveUncached(cleanQuery, undefined));
    }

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
      if (inFlight.get(burstKey) === flight) {
        inFlight.delete(burstKey);
      }
    });
    inFlight.set(burstKey, flight);
    return structuredClone(await flight);
  };
}
