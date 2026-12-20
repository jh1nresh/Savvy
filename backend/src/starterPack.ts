import type {
  BoundingBox,
  CanonicalPlaceCategory,
  CanonicalPlaceWithSocialLinks,
  CanonicalSocialPlacesStore,
} from "./canonicalSocialPlaces.js";

const STARTER_LANGUAGES = ["en", "zh-Hant", "zh-Hans", "ja", "ko"] as const;
type StarterLanguage = (typeof STARTER_LANGUAGES)[number];

export type StarterPackSource = "savvy_consensus" | "local_favorites" | "unavailable";

export type StarterPackFocus = "all" | "food" | "travel";

export function parseStarterPackFocus(raw: string | null | undefined): StarterPackFocus | null {
  const value = (raw ?? "").trim().toLowerCase();
  if (!value || value === "all") return "all";
  if (value === "food" || value === "travel") return value;
  return null;
}

const CANONICAL_FOOD_CATEGORIES: readonly CanonicalPlaceCategory[] = [
  "restaurant",
  "cafe",
  "dessert",
  "bar",
  "night_market",
  "other",
];

const CANONICAL_TRAVEL_CATEGORIES: readonly CanonicalPlaceCategory[] = [
  "attraction",
  "hotel",
  "shopping",
  "street_walk",
];

export function canonicalCategoriesForFocus(
  focus: StarterPackFocus,
): readonly CanonicalPlaceCategory[] | undefined {
  if (focus === "food") return CANONICAL_FOOD_CATEGORIES;
  if (focus === "travel") return CANONICAL_TRAVEL_CATEGORIES;
  return undefined;
}

export function matchesStarterPackFocus(category: string | null | undefined, focus: StarterPackFocus): boolean {
  if (focus === "all") return true;
  const normalized = normalizeStarterCategory(category);
  if (focus === "food") {
    return (
      normalized === "food" ||
      normalized === "cafe" ||
      normalized === "dessert" ||
      normalized === "bar" ||
      normalized === "night_market"
    );
  }
  return normalized === "attraction" || normalized === "shopping" || normalized === "hotel";
}

export type StarterPackPlace = {
  id: string;
  savvy_place_id: string | null;
  google_place_id: string | null;
  apple_muid: string | null;
  name: string;
  address: string;
  city: string;
  category: string;
  latitude: number;
  longitude: number;
  summary: string | null;
  rating: number | null;
  review_count: number | null;
  source_url: string | null;
  source_handle: string | null;
  recommender: string | null;
  is_zero_ad_consensus: boolean;
};

export type StarterPackResponse = {
  schema_version: "1.0";
  city: string;
  source: StarterPackSource;
  badge_en: string;
  badge_zh: string;
  cached: boolean;
  places: StarterPackPlace[];
};

export type StarterPackGooglePlace = {
  id: string;
  name: string;
  address: string;
  city: string;
  category: string;
  latitude: number;
  longitude: number;
  summary: string | null;
  rating: number | null;
  reviewCount: number | null;
  mapsUri: string | null;
};

export type StarterPackGoogleSearcher = (input: {
  city: string;
  lat: number | null;
  lng: number | null;
  limit: number;
  focus?: StarterPackFocus;
  language?: StarterLanguage;
}) => Promise<StarterPackGooglePlace[]>;

export interface StarterPackService {
  getStarterPack(input: {
    lat: number | null;
    lng: number | null;
    city: string | null;
    limit?: number;
    focus?: StarterPackFocus;
    language?: StarterLanguage;
  }): Promise<StarterPackResponse>;
}

const DEFAULT_LIMIT = 6;
const MIN_LIMIT = 3;
const MAX_LIMIT = 10;
const MIN_CANONICAL_RESULTS = 3;
const BBOX_LAT_DELTA = 0.22; // ~24 km
const DEFAULT_CACHE_TTL_MS = 24 * 60 * 60 * 1000;
const DEFAULT_MAX_CACHE_ENTRIES = 200;

/**
 * Single compiled regexes for ubiquitous global chains excluded from local starter packs
 * (O(1) single-pass match instead of scanning 37 separate regexes per candidate).
 */
const EXCLUDED_ASCII_CHAIN_RE =
  /\b(?:starbucks|mcdonald'?s|subway|dunkin'?(?:\s+donuts)?|wendy'?s|taco\s*bell|burger\s*king|kfc|kentucky\s+fried\s+chicken|domino'?s|pizza\s*hut|7-?eleven|chipotle|chick-?fil-?a|panera\s+bread|panda\s+express|popeyes|jack\s+in\s+the\s+box|carl'?s\s+jr|sonic\s+drive-?in|little\s+caesars|papa\s+john'?s|arby'?s|whataburger|denny'?s|ihop|applebee'?s|chili'?s|olive\s+garden|cheesecake\s+factory|familymart|lawson|luckin\s+coffee)\b/i;

const EXCLUDED_CJK_CHAIN_RE = /星巴克|麥當勞|麦当劳|肯德基|瑞幸咖啡/;

export function isExcludedChainName(name: string): boolean {
  const trimmed = name.trim();
  if (!trimmed) return true;
  return EXCLUDED_ASCII_CHAIN_RE.test(trimmed) || EXCLUDED_CJK_CHAIN_RE.test(trimmed);
}

export function normalizeStarterCategory(raw: string | null | undefined): string {
  const value = (raw ?? "").trim().toLowerCase();
  if (!value) return "food";
  if (
    value.includes("cafe") ||
    value.includes("coffee") ||
    value.includes("espresso") ||
    value.includes("tea") ||
    value.includes("bakery")
  ) {
    return "cafe";
  }
  if (value.includes("dessert") || value.includes("ice_cream") || value.includes("pastry")) {
    return "dessert";
  }
  // Check food/barbecue/sushi/salad BEFORE bar so "barbecue_restaurant" / "sushi_bar" / "salad_bar" never match "bar".
  if (
    value.includes("barbecue") ||
    value.includes("bbq") ||
    value.includes("restaurant") ||
    value.includes("food") ||
    value.includes("bistro") ||
    value.includes("diner") ||
    value.includes("ramen") ||
    value.includes("sushi") ||
    value.includes("salad") ||
    value.includes("taco") ||
    value.includes("pizza") ||
    value.includes("steak") ||
    value.includes("brunch") ||
    value.includes("noodle")
  ) {
    return "food";
  }
  if (
    /(?:^|[^a-z0-9])(?:bar|pub)(?:$|[^a-z0-9])/.test(value) ||
    value.includes("cocktail") ||
    value.includes("brewery") ||
    value.includes("winery") ||
    value.includes("night_club") ||
    value.includes("nightlife")
  ) {
    return "bar";
  }
  if (value.includes("night_market") || value.includes("night market")) {
    return "night_market";
  }
  if (
    value.includes("attraction") ||
    value.includes("museum") ||
    value.includes("park") ||
    value.includes("landmark") ||
    value.includes("gallery") ||
    value.includes("street_walk") ||
    value.includes("street walk") ||
    value.includes("temple") ||
    value.includes("shrine") ||
    value.includes("viewpoint") ||
    value.includes("sightseeing")
  ) {
    return "attraction";
  }
  if (value.includes("shop") || value.includes("market") || value.includes("store") || value.includes("book")) {
    return "shopping";
  }
  if (value.includes("hotel") || value.includes("lodging")) {
    return "hotel";
  }
  return "food";
}

function isFiniteCoordinate(lat: number, lng: number): boolean {
  return (
    Number.isFinite(lat) &&
    Number.isFinite(lng) &&
    lat >= -90 &&
    lat <= 90 &&
    lng >= -180 &&
    lng <= 180 &&
    !(Math.abs(lat) < 0.0001 && Math.abs(lng) < 0.0001)
  );
}

/**
 * Selects up to `limit` places while deduplicating normalized names and
 * interleaving categories so a starter pack mixes food, coffee, and spots
 * instead of returning 6 identical entries.
 */
export function selectDiverseStarterPlaces<T extends { name: string; category: string; latitude: number; longitude: number }>(
  candidates: T[],
  limit: number,
): T[] {
  const clampedLimit = Math.max(1, Math.min(limit, MAX_LIMIT));
  const seenNames = new Set<string>();
  const buckets = new Map<string, T[]>();

  for (const item of candidates) {
    if (!isFiniteCoordinate(item.latitude, item.longitude)) continue;
    const cleanName = item.name.trim();
    if (!cleanName || isExcludedChainName(cleanName)) continue;
    const key = cleanName.toLowerCase().replace(/\s+/g, " ");
    if (seenNames.has(key)) continue;
    seenNames.add(key);

    const cat = normalizeStarterCategory(item.category);
    const list = buckets.get(cat);
    if (list) list.push(item);
    else buckets.set(cat, [item]);
  }

  const orderedCategories = Array.from(buckets.keys());
  const selected: T[] = [];
  let round = 0;

  while (selected.length < clampedLimit) {
    let addedInRound = false;
    for (const cat of orderedCategories) {
      const list = buckets.get(cat);
      if (list && round < list.length) {
        selected.push(list[round]!);
        addedInRound = true;
        if (selected.length >= clampedLimit) break;
      }
    }
    if (!addedInRound) break;
    round += 1;
  }

  return selected;
}

const MAX_NEARBY_METERS = 28_000;

function haversineMeters(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  const clamped = Math.min(1, Math.max(0, a));
  return 6_371_000 * 2 * Math.atan2(Math.sqrt(clamped), Math.sqrt(1 - clamped));
}

function buildBoundingBox(lat: number, lng: number): BoundingBox {
  const cosLat = Math.max(0.2, Math.cos((lat * Math.PI) / 180));
  const lngDelta = Math.min(2.0, BBOX_LAT_DELTA / cosLat);
  return {
    minLat: Math.max(-85, lat - BBOX_LAT_DELTA),
    maxLat: Math.min(85, lat + BBOX_LAT_DELTA),
    minLng: Math.max(-180, lng - lngDelta),
    maxLng: Math.min(180, lng + lngDelta),
  };
}

function normalizeCitySlug(raw: string | null | undefined): string | null {
  const trimmed = (raw ?? "").trim();
  if (!trimmed) return null;
  const primary = trimmed.split(",")[0]?.trim() ?? trimmed;
  const slug = primary
    .toLowerCase()
    .replace(/\bcity\b/g, "")
    .replace(/[^a-z0-9\u4e00-\u9fff]+/g, "_")
    .replace(/^_+|_+$/g, "");
  return slug || null;
}

const KNOWN_CITY_ALIASES: Record<string, string> = {
  taipei: "taipei",
  "台北": "taipei",
  "臺北": "taipei",
  "台北市": "taipei",
  "臺北市": "taipei",
  shanghai: "shanghai",
  "上海": "shanghai",
  "上海市": "shanghai",
  beijing: "beijing",
  "北京": "beijing",
  shenzhen: "shenzhen",
  "深圳": "shenzhen",
  chengdu: "chengdu",
  "成都": "chengdu",
  guangzhou: "guangzhou",
  "廣州": "guangzhou",
  "广州": "guangzhou",
  kaohsiung: "kaohsiung",
  "高雄": "kaohsiung",
  taichung: "taichung",
  "台中": "taichung",
  "臺中": "taichung",
};

function canonicalCityQueryFromInput(city: string | null): string | undefined {
  if (!city) return undefined;
  const slug = normalizeCitySlug(city);
  if (!slug) return undefined;
  return KNOWN_CITY_ALIASES[slug] ?? (/^[a-z0-9_-]+$/.test(slug) ? slug : undefined);
}

function formatCityDisplayLabel(rawCity: string | null, fallbackCity?: string): string {
  const candidate = (rawCity ?? "").trim() || (fallbackCity ?? "").trim();
  if (!candidate) return "Nearby";
  if (/[A-Z]/.test(candidate) || /[\u4e00-\u9fff]/.test(candidate)) {
    return candidate;
  }
  return candidate
    .split(/[\s_-]+/)
    .filter(Boolean)
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(" ");
}

function mapCanonicalToStarterPlace(place: CanonicalPlaceWithSocialLinks, language: StarterLanguage): StarterPackPlace {
  const firstLink = place.social_links[0];
  const names = place.localized_names;
  const chinese = language === "zh-Hant" || language === "zh-Hans";
  const chineseName = language === "zh-Hans"
    ? names.zh_hans?.trim() || names.zh_hant?.trim()
    : names.zh_hant?.trim() || names.zh_hans?.trim();
  const displayName = (chinese && chineseName) || names.en?.trim() || place.canonical_name;
  const address =
    place.address?.trim() ||
    [place.district?.trim(), formatCityDisplayLabel(place.city)]
      .filter((s): s is string => Boolean(s))
      .join(", ");
  const consensus = place.unbiased_consensus;
  const summary = chinese
    ? consensus.summary?.trim() || null
    : consensus.summary_en?.trim() || (language === "en" ? null : consensus.summary?.trim() || null);

  return {
    id: `savvy:${place.savvy_place_id}`,
    savvy_place_id: place.savvy_place_id,
    google_place_id: place.external_refs.google_place_id ?? null,
    apple_muid: place.external_refs.apple_muid ?? null,
    name: displayName,
    address: address || displayName,
    city: formatCityDisplayLabel(place.city),
    category: normalizeStarterCategory(place.category),
    latitude: place.canonical_wgs84.lat,
    longitude: place.canonical_wgs84.lng,
    summary,
    rating: null,
    review_count: place.unbiased_consensus.source_count || null,
    source_url: firstLink?.canonical_url ?? null,
    source_handle: firstLink?.creator_handle ?? null,
    recommender: firstLink?.creator_display_name ?? firstLink?.creator_handle ?? null,
    is_zero_ad_consensus: place.unbiased_consensus.anti_ad_badge.zero_paid_ads,
  };
}

export async function searchGoogleStarterPlaces(input: {
  city: string;
  lat: number | null;
  lng: number | null;
  limit: number;
  focus?: StarterPackFocus;
  language?: StarterLanguage;
  apiKey?: string;
  fetcher?: typeof fetch;
}): Promise<StarterPackGooglePlace[]> {
  const apiKey = (input.apiKey ?? process.env.GOOGLE_PLACES_API_KEY ?? "").trim();
  if (!apiKey) return [];
  const fetcher = input.fetcher ?? globalThis.fetch;

  const targetCount = Math.min(20, Math.max(input.limit * 2 + 4, 14));
  const queryCity = input.city.trim();
  const focus = input.focus ?? "all";
  const baseQuery =
    focus === "travel"
      ? "best local attractions, landmarks, and museums"
      : focus === "food"
        ? "best local restaurants, desserts, and specialty coffee shops"
        : "best local restaurants and specialty coffee shops";
  const textQuery = queryCity ? `${baseQuery} in ${queryCity}` : baseQuery;

  const body: Record<string, unknown> = {
    textQuery,
    languageCode: input.language === "zh-Hant" ? "zh-TW" : input.language === "zh-Hans" ? "zh-CN" : input.language ?? "en",
    maxResultCount: targetCount,
    minRating: 4.0,
    rankPreference: "RELEVANCE",
  };
  if (input.lat !== null && input.lng !== null && isFiniteCoordinate(input.lat, input.lng)) {
    body.locationBias = {
      circle: {
        center: { latitude: input.lat, longitude: input.lng },
        radius: 18000,
      },
    };
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  try {
    const response = await fetcher("https://places.googleapis.com/v1/places:searchText", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask":
          "places.id,places.displayName,places.formattedAddress,places.rating,places.userRatingCount,places.primaryType,places.types,places.location,places.editorialSummary,places.googleMapsUri",
      },
      body: JSON.stringify(body),
      signal: controller.signal,
    });
    if (!response.ok) return [];
    const payload = (await response.json()) as {
      places?: Array<{
        id?: string;
        displayName?: { text?: string };
        formattedAddress?: string;
        rating?: number;
        userRatingCount?: number;
        primaryType?: string;
        types?: string[];
        location?: { latitude?: number; longitude?: number };
        editorialSummary?: { text?: string };
        googleMapsUri?: string;
      }>;
    };

    const raw = (payload.places ?? [])
      .map((place): StarterPackGooglePlace | null => {
        const name = place.displayName?.text?.trim() ?? "";
        const lat = place.location?.latitude;
        const lng = place.location?.longitude;
        if (!name || typeof lat !== "number" || typeof lng !== "number" || !isFiniteCoordinate(lat, lng)) {
          return null;
        }
        const id = place.id?.trim() || `${name.toLowerCase()}@${lat.toFixed(4)},${lng.toFixed(4)}`;
        const category = normalizeStarterCategory(place.primaryType ?? place.types?.[0]);
        return {
          id,
          name,
          address: place.formattedAddress?.trim() || queryCity || name,
          city: queryCity || "Nearby",
          category,
          latitude: lat,
          longitude: lng,
          summary: place.editorialSummary?.text?.trim() || null,
          rating: typeof place.rating === "number" && Number.isFinite(place.rating) ? place.rating : null,
          reviewCount:
            typeof place.userRatingCount === "number" && Number.isFinite(place.userRatingCount)
              ? Math.round(place.userRatingCount)
              : null,
          mapsUri: place.googleMapsUri?.trim() || null,
        };
      })
      .filter((item): item is StarterPackGooglePlace => item !== null);

    raw.sort((a, b) => {
      const scoreA = (a.rating ?? 4.0) * 10 + Math.log10(Math.max(10, a.reviewCount ?? 10)) * 3;
      const scoreB = (b.rating ?? 4.0) * 10 + Math.log10(Math.max(10, b.reviewCount ?? 10)) * 3;
      return scoreB - scoreA;
    });

    return raw;
  } catch {
    return [];
  } finally {
    clearTimeout(timer);
  }
}

type CacheEntry = {
  expiresAt: number;
  response: StarterPackResponse;
};

export function createStarterPackService(options: {
  canonicalStore: CanonicalSocialPlacesStore;
  googleSearcher?: StarterPackGoogleSearcher;
  cacheTtlMs?: number;
  maxCacheEntries?: number;
  now?: () => number;
}): StarterPackService {
  const ttlMs = options.cacheTtlMs ?? DEFAULT_CACHE_TTL_MS;
  const maxEntries = options.maxCacheEntries ?? DEFAULT_MAX_CACHE_ENTRIES;
  const now = options.now ?? (() => Date.now());
  const googleSearcher =
    options.googleSearcher ??
    ((input) => searchGoogleStarterPlaces({ ...input }));

  const cache = new Map<string, CacheEntry>();
  const inFlight = new Map<string, Promise<StarterPackResponse>>();

  function cacheKeyFor(
    lat: number | null,
    lng: number | null,
    city: string | null,
    limit: number,
    focus: StarterPackFocus,
  ): string {
    const citySlug = normalizeCitySlug(city);
    const hasGeo = lat !== null && lng !== null && isFiniteCoordinate(lat, lng);
    const focusSuffix = focus === "all" ? "" : `:f${focus}`;
    if (citySlug && hasGeo) {
      // Include a ~22 km coordinate bucket so same-named cities (e.g. Portland, OR vs Portland, ME) never collide.
      const latBucket = (Math.round(lat * 5) / 5).toFixed(1);
      const lngBucket = (Math.round(lng * 5) / 5).toFixed(1);
      return `city:${citySlug}@${latBucket},${lngBucket}:l${limit}${focusSuffix}`;
    }
    if (citySlug) return `city:${citySlug}:l${limit}${focusSuffix}`;
    if (hasGeo) {
      const latBucket = (Math.round(lat * 10) / 10).toFixed(1);
      const lngBucket = (Math.round(lng * 10) / 10).toFixed(1);
      return `geo:${latBucket},${lngBucket}:l${limit}${focusSuffix}`;
    }
    return `empty:l${limit}${focusSuffix}`;
  }

  function readCache(key: string): StarterPackResponse | null {
    const hit = cache.get(key);
    if (!hit) return null;
    if (hit.expiresAt <= now()) {
      cache.delete(key);
      return null;
    }
    cache.delete(key);
    cache.set(key, hit);
    return { ...hit.response, cached: true };
  }

  function writeCache(key: string, response: StarterPackResponse): void {
    if (response.places.length === 0) return;
    if (cache.size >= maxEntries && !cache.has(key)) {
      const oldestKey = cache.keys().next().value;
      if (oldestKey !== undefined) cache.delete(oldestKey);
    }
    cache.set(key, {
      expiresAt: now() + ttlMs,
      response: { ...response, cached: false },
    });
  }

  async function computeStarterPack(input: {
    lat: number | null;
    lng: number | null;
    city: string | null;
    limit: number;
    focus: StarterPackFocus;
    language: StarterLanguage;
  }): Promise<StarterPackResponse> {
    const { lat, lng, city, limit, focus } = input;
    const focusCategories = canonicalCategoriesForFocus(focus);
    let canonicalCandidates: CanonicalPlaceWithSocialLinks[] = [];

    const hasGeo = lat !== null && lng !== null && isFiniteCoordinate(lat, lng);
    const bbox = hasGeo ? buildBoundingBox(lat, lng) : undefined;
    const nearby = (latitude: number, longitude: number) =>
      !hasGeo || haversineMeters(lat, lng, latitude, longitude) <= MAX_NEARBY_METERS;

    try {
      if (bbox) {
        const listed = await options.canonicalStore.listPlaces({
          bbox,
          categories: focusCategories,
          limit: 40,
        });
        canonicalCandidates = listed.places.filter(
          (p) => matchesStarterPackFocus(p.category, focus) && nearby(p.canonical_wgs84.lat, p.canonical_wgs84.lng),
        );
      }
      if (canonicalCandidates.length < MIN_CANONICAL_RESULTS) {
        const canonicalCity = canonicalCityQueryFromInput(city);
        if (canonicalCity) {
          const listed = await options.canonicalStore.listPlaces({
            city: canonicalCity,
            categories: focusCategories,
            limit: 40,
          });
          const localMatches = listed.places.filter((p) =>
            matchesStarterPackFocus(p.category, focus) && nearby(p.canonical_wgs84.lat, p.canonical_wgs84.lng)
          );
          if (localMatches.length > 0) {
            const seenIds = new Set(canonicalCandidates.map((p) => p.savvy_place_id));
            for (const match of localMatches) {
              if (!seenIds.has(match.savvy_place_id)) {
                seenIds.add(match.savvy_place_id);
                canonicalCandidates.push(match);
              }
            }
          }
        }
      }
    } catch {
      canonicalCandidates = [];
    }

    const mappedCanonical = canonicalCandidates.map(place => mapCanonicalToStarterPlace(place, input.language));
    const diverseCanonical = selectDiverseStarterPlaces(mappedCanonical, limit);

    if (diverseCanonical.length >= MIN_CANONICAL_RESULTS) {
      const resolvedCity = formatCityDisplayLabel(city, diverseCanonical[0]?.city);
      return {
        schema_version: "1.0",
        city: resolvedCity,
        source: "savvy_consensus",
        badge_en: "Savvy Zero-Ad Picks",
        badge_zh: "Savvy 無業配精選",
        cached: false,
        places: diverseCanonical,
      };
    }

    const displayCity = formatCityDisplayLabel(city);
    const googleRaw = await googleSearcher({
      city: city?.trim() ?? "",
      lat,
      lng,
      limit,
      focus,
      language: input.language,
    }).catch(() => []);

    const mappedGoogle: StarterPackPlace[] = googleRaw
      .filter(item => nearby(item.latitude, item.longitude))
      .map((item) => ({
        id: `gplace:${item.id}`,
        savvy_place_id: null,
        google_place_id: item.id,
        apple_muid: null,
        name: item.name,
        address: item.address,
        city: formatCityDisplayLabel(city, item.city),
        category: normalizeStarterCategory(item.category),
        latitude: item.latitude,
        longitude: item.longitude,
        summary: item.summary,
        rating: item.rating,
        review_count: item.reviewCount,
        source_url: item.mapsUri,
        source_handle: null,
        recommender: null,
        is_zero_ad_consensus: false,
      }))
      .filter((item) => matchesStarterPackFocus(item.category, focus));

    const diverseGoogle = selectDiverseStarterPlaces(mappedGoogle, limit);
    if (diverseGoogle.length > 0) {
      return {
        schema_version: "1.0",
        city: displayCity,
        source: "local_favorites",
        badge_en: "Local Starter Picks",
        badge_zh: "在地精選入門包",
        cached: false,
        places: diverseGoogle,
      };
    }

    if (diverseCanonical.length > 0) {
      return {
        schema_version: "1.0",
        city: formatCityDisplayLabel(city, diverseCanonical[0]?.city),
        source: "savvy_consensus",
        badge_en: "Savvy Zero-Ad Picks",
        badge_zh: "Savvy 無業配精選",
        cached: false,
        places: diverseCanonical,
      };
    }

    return {
      schema_version: "1.0",
      city: displayCity,
      source: "unavailable",
      badge_en: "Local Starter Picks",
      badge_zh: "在地精選入門包",
      cached: false,
      places: [],
    };
  }

  return {
    async getStarterPack(input) {
      const limit = Math.max(MIN_LIMIT, Math.min(Math.round(input.limit ?? DEFAULT_LIMIT), MAX_LIMIT));
      const focus: StarterPackFocus = input.focus ?? "all";
      const language = input.language ?? "en";
      const key = language + ":" + cacheKeyFor(input.lat, input.lng, input.city, limit, focus);

      const cached = readCache(key);
      if (cached) return cached;

      const existing = inFlight.get(key);
      if (existing) {
        const result = await existing;
        return { ...result, cached: true };
      }

      const promise = computeStarterPack({
        lat: input.lat,
        lng: input.lng,
        city: input.city,
        language,
        limit,
        focus,
      })
        .then((result) => {
          writeCache(key, result);
          return result;
        })
        .finally(() => {
          inFlight.delete(key);
        });

      inFlight.set(key, promise);
      return promise;
    },
  };
}

export async function evaluatePublicStarterPackRequest(input: {
  method: string | undefined;
  url: URL;
  service: StarterPackService;
}): Promise<{ statusCode: number; body: unknown }> {
  if (input.method !== "GET") {
    return { statusCode: 405, body: { error: "Method not allowed" } };
  }

  const rawLat = input.url.searchParams.get("lat");
  const rawLng = input.url.searchParams.get("lng");
  const rawCity = input.url.searchParams.get("city")?.trim() ?? "";
  const rawLimit = input.url.searchParams.get("limit");
  const language = STARTER_LANGUAGES.find(code => code === input.url.searchParams.get("lang")) ?? "en";
  const rawFocus = input.url.searchParams.get("focus");

  const focus = parseStarterPackFocus(rawFocus);
  if (!focus) {
    return { statusCode: 400, body: { error: "focus must be one of all, food, travel" } };
  }

  if (rawCity.length > 80) {
    return { statusCode: 400, body: { error: "city must be at most 80 characters" } };
  }

  let lat: number | null = null;
  let lng: number | null = null;
  if (rawLat !== null || rawLng !== null) {
    if (rawLat === null || rawLng === null) {
      return { statusCode: 400, body: { error: "lat and lng must be provided together" } };
    }
    const parsedLat = Number(rawLat);
    const parsedLng = Number(rawLng);
    if (!isFiniteCoordinate(parsedLat, parsedLng)) {
      return { statusCode: 400, body: { error: "lat and lng must be valid finite WGS-84 coordinates" } };
    }
    lat = parsedLat;
    lng = parsedLng;
  }

  if (lat === null && !rawCity) {
    return { statusCode: 400, body: { error: "Provide lat/lng or city" } };
  }

  let limit = DEFAULT_LIMIT;
  if (rawLimit !== null && rawLimit.trim() !== "") {
    const parsedLimit = Number(rawLimit);
    if (!Number.isInteger(parsedLimit) || parsedLimit < MIN_LIMIT || parsedLimit > MAX_LIMIT) {
      return {
        statusCode: 400,
        body: { error: `limit must be an integer between ${MIN_LIMIT} and ${MAX_LIMIT}` },
      };
    }
    limit = parsedLimit;
  }

  const pack = await input.service.getStarterPack({
    lat,
    lng,
    city: rawCity || null,
    language,
    limit,
    focus,
  });

  return { statusCode: 200, body: pack };
}
