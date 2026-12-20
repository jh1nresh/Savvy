import {
  extractCanonicalGooglePlaceId,
  normalizeGoogleMapsUrl,
} from "./mapsExperienceTools.js";
import { isInsideMainlandChinaCoords } from "./placePhotoProxy.js";
import {
  RelatedPlaceSourcesOwnerRateLimiter,
  type RelatedPlaceSourcesQuotaResult,
} from "./relatedPlaceSourcesEndpoint.js";

export type AssistantLocale = "zh-Hant" | "en";
export type AssistantPlaceStatus = "want_to_go" | "visited";
export type AssistantHistoryRole = "user" | "assistant";

export type AssistantHistoryTurn = {
  role: AssistantHistoryRole;
  text: string;
};

export type AssistantPlaceInput = {
  id: string;
  name: string;
  address?: string;
  city?: string;
  category?: string;
  status: AssistantPlaceStatus;
  openingHours?: string;
  note?: string;
  latitude?: number;
  longitude?: number;
};

export type AssistantQueryRequest = {
  query: string;
  locale: AssistantLocale;
  city?: string;
  places: AssistantPlaceInput[];
  history?: AssistantHistoryTurn[];
  supportsGroundingSources?: boolean;
  nearby?: AssistantLatLng;
};

export type AssistantTaxiCard = {
  placeId: string;
  localName: string;
  localAddress: string;
};

export type AssistantGroundingPlace = {
  title: string;
  uri: string;
  placeId?: string;
};

export type AssistantLatLng = {
  latitude: number;
  longitude: number;
};

export type AssistantGroundingConfig = {
  enableGoogleMaps: boolean;
  latLng?: AssistantLatLng;
};

export type AssistantQueryResponse = {
  answer: string;
  matchedPlaceIds: string[];
  detectedUrl: string | null;
  taxiCard: AssistantTaxiCard | null;
  groundingPlaces?: AssistantGroundingPlace[];
  mode: "gemini" | "fallback";
  model?: string;
};

export const ASSISTANT_QUERY_MAX_BODY_BYTES = 128 * 1_024;
export const ASSISTANT_QUERY_MAX_CHARS = 800;
export const ASSISTANT_ANSWER_MAX_CHARS = 1_200;
export const ASSISTANT_MAX_HISTORY_TURNS = 8;
export const ASSISTANT_HISTORY_TURN_MAX_CHARS = 1_200;
export const ASSISTANT_OPENING_HOURS_MAX_CHARS = 160;
export const ASSISTANT_MAX_PLACES = 200;
export const ASSISTANT_MAX_MATCHED_PLACE_IDS = 12;
export const ASSISTANT_MAX_GROUNDING_PLACES = 6;
export const ASSISTANT_GEMINI_TIMEOUT_MS = 20_000;
export const ASSISTANT_GEMINI_RESPONSE_MAX_BYTES = 256 * 1_024;

export class AssistantQueryInputError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "AssistantQueryInputError";
  }
}

export function createAssistantQueryRateLimiter(
  limit = 20,
  windowMs = 60 * 1_000,
  now: () => number = Date.now,
): RelatedPlaceSourcesOwnerRateLimiter {
  return new RelatedPlaceSourcesOwnerRateLimiter(limit, windowMs, 10_000, now);
}

function stripControlChars(value: string): string {
  return value.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/gu, "");
}

function clampChars(value: string, maxChars: number): string {
  const clean = stripControlChars(value).trim();
  const chars = Array.from(clean);
  if (chars.length <= maxChars) return clean;
  if (maxChars <= 1) return chars.slice(0, maxChars).join("");
  return `${chars.slice(0, maxChars - 1).join("").trimEnd()}…`;
}

function optionalStringField(value: unknown, maxChars: number): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") return undefined;
  const trimmed = clampChars(value, maxChars);
  return trimmed.length > 0 ? trimmed : undefined;
}

function normalizeLocale(value: unknown): AssistantLocale {
  if (value === undefined || value === null) return "zh-Hant";
  if (typeof value !== "string") {
    throw new AssistantQueryInputError("locale must be a string");
  }
  const lowered = value.trim().toLowerCase();
  if (!lowered) return "zh-Hant";
  if (lowered === "en" || lowered.startsWith("en-") || lowered.startsWith("en_")) {
    return "en";
  }
  if (lowered === "zh-hant" || lowered.startsWith("zh")) {
    return "zh-Hant";
  }
  throw new AssistantQueryInputError("locale must be 'zh-Hant' or 'en'");
}

function normalizePlaceStatus(value: unknown): AssistantPlaceStatus {
  if (value === undefined || value === null) return "want_to_go";
  if (typeof value !== "string") return "want_to_go";
  const lowered = value.trim().toLowerCase();
  if (lowered === "visited") return "visited";
  if (lowered === "want_to_go" || lowered === "wanttogo") return "want_to_go";
  return "want_to_go";
}

export function normalizeAssistantQueryRequest(raw: unknown): AssistantQueryRequest {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    throw new AssistantQueryInputError("Request body must be a JSON object");
  }
  const body = raw as Record<string, unknown>;
  if (typeof body.query !== "string") {
    throw new AssistantQueryInputError("query is required");
  }
  const query = stripControlChars(body.query).trim();
  const queryChars = Array.from(query).length;
  if (queryChars < 1 || queryChars > ASSISTANT_QUERY_MAX_CHARS) {
    throw new AssistantQueryInputError(
      `query must be between 1 and ${ASSISTANT_QUERY_MAX_CHARS} characters`,
    );
  }

  const locale = normalizeLocale(body.locale);

  let city: string | undefined;
  if (body.city !== undefined && body.city !== null) {
    if (typeof body.city !== "string") {
      throw new AssistantQueryInputError("city must be a string");
    }
    city = optionalStringField(body.city, 100);
  }

  if (!Array.isArray(body.places)) {
    throw new AssistantQueryInputError("places must be an array");
  }
  if (body.places.length > ASSISTANT_MAX_PLACES) {
    throw new AssistantQueryInputError(`places cannot exceed ${ASSISTANT_MAX_PLACES} items`);
  }

  const places: AssistantPlaceInput[] = [];
  const seenIds = new Set<string>();
  for (let i = 0; i < body.places.length; i += 1) {
    const item = body.places[i];
    if (!item || typeof item !== "object" || Array.isArray(item)) {
      throw new AssistantQueryInputError(`places[${i}] must be an object`);
    }
    const obj = item as Record<string, unknown>;
    if (typeof obj.id !== "string" || typeof obj.name !== "string") {
      throw new AssistantQueryInputError(`places[${i}] requires string id and name`);
    }
    const id = stripControlChars(obj.id).trim();
    const name = clampChars(obj.name, 200);
    if (!id || Array.from(id).length > 120 || !name) {
      throw new AssistantQueryInputError(`places[${i}] has invalid id or name`);
    }
    if (seenIds.has(id)) continue;
    seenIds.add(id);

    const place: AssistantPlaceInput = {
      id,
      name,
      status: normalizePlaceStatus(obj.status),
    };
    const address = optionalStringField(obj.address, 300);
    const placeCity = optionalStringField(obj.city, 100);
    const category = optionalStringField(obj.category, 80);
    const openingHours = optionalStringField(obj.openingHours, ASSISTANT_OPENING_HOURS_MAX_CHARS);
    const note = optionalStringField(obj.note, 400);
    if (address !== undefined) place.address = address;
    if (placeCity !== undefined) place.city = placeCity;
    if (category !== undefined) place.category = category;
    if (openingHours !== undefined) place.openingHours = openingHours;
    if (note !== undefined) place.note = note;
    if (
      typeof obj.latitude === "number"
      && typeof obj.longitude === "number"
      && Number.isFinite(obj.latitude)
      && Number.isFinite(obj.longitude)
      && obj.latitude >= -90
      && obj.latitude <= 90
      && obj.longitude >= -180
      && obj.longitude <= 180
      && !(obj.latitude === 0 && obj.longitude === 0)
    ) {
      place.latitude = obj.latitude;
      place.longitude = obj.longitude;
    }
    places.push(place);
  }

  let history: AssistantHistoryTurn[] | undefined;
  if (body.history !== undefined && body.history !== null) {
    if (!Array.isArray(body.history)) {
      throw new AssistantQueryInputError("history must be an array");
    }
    if (body.history.length > 40) {
      throw new AssistantQueryInputError("history cannot exceed 40 turns");
    }
    const normalizedTurns: AssistantHistoryTurn[] = [];
    for (let i = 0; i < body.history.length; i += 1) {
      const turn = body.history[i];
      if (!turn || typeof turn !== "object" || Array.isArray(turn)) {
        throw new AssistantQueryInputError(`history[${i}] must be an object`);
      }
      const entry = turn as Record<string, unknown>;
      if (entry.role !== "user" && entry.role !== "assistant") {
        throw new AssistantQueryInputError(`history[${i}].role must be 'user' or 'assistant'`);
      }
      if (typeof entry.text !== "string") {
        throw new AssistantQueryInputError(`history[${i}].text must be a string`);
      }
      const text = clampChars(entry.text, ASSISTANT_HISTORY_TURN_MAX_CHARS);
      if (!text) {
        throw new AssistantQueryInputError(`history[${i}].text must not be empty`);
      }
      normalizedTurns.push({ role: entry.role, text });
    }
    const recentTurns = normalizedTurns.slice(-ASSISTANT_MAX_HISTORY_TURNS);
    if (recentTurns.length > 0) {
      history = recentTurns;
    }
  }

  let supportsGroundingSources = false;
  if (body.supportsGroundingSources !== undefined && body.supportsGroundingSources !== null) {
    if (typeof body.supportsGroundingSources !== "boolean") {
      throw new AssistantQueryInputError("supportsGroundingSources must be a boolean");
    }
    supportsGroundingSources = body.supportsGroundingSources;
  }

  let nearby: AssistantLatLng | undefined;
  if (supportsGroundingSources && places.length === 0 && body.nearby != null) {
    if (typeof body.nearby !== "object" || Array.isArray(body.nearby)) {
      throw new AssistantQueryInputError("Invalid nearby location");
    }
    const { latitude, longitude } = body.nearby as Record<string, unknown>;
    if (typeof latitude !== "number" || !Number.isFinite(latitude) || Math.abs(latitude) > 90
      || typeof longitude !== "number" || !Number.isFinite(longitude) || Math.abs(longitude) > 180) {
      throw new AssistantQueryInputError("Invalid nearby location");
    }
    const roundedLat = Math.round(latitude * 100) / 100 || 0;
    const roundedLng = Math.round(longitude * 100) / 100 || 0;
    if (roundedLat === 0 && roundedLng === 0) {
      throw new AssistantQueryInputError("Invalid nearby location");
    }
    nearby = { latitude: roundedLat, longitude: roundedLng };
  }

  return {
    query,
    locale,
    ...(city ? { city } : {}),
    places,
    ...(history ? { history } : {}),
    ...(nearby ? { nearby } : {}),
    ...(supportsGroundingSources ? { supportsGroundingSources: true } : {}),
  };
}

export function extractDetectedUrl(query: string): string | null {
  const match = query.match(/https?:\/\/[^\s<>"{}|\\^`[\]]+/i);
  if (!match) return null;
  const trimmed = match[0].replace(/[),.;!?'"\u3001\u3002\uff0c\uff01\uff1f\uff09\u300d\u300f]+$/u, "");
  if (trimmed.length > 2_048) return null;
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") return null;
    if (!parsed.hostname) return null;
    return parsed.href;
  } catch {
    return null;
  }
}

export const ASSISTANT_GEMINI_DEFAULT_MODELS = [
  "gemini-4-hydrogen",
  "gemini-3.5-flash",
  "gemini-2.5-flash",
] as const;
export const ASSISTANT_GEMINI_FALLBACK_MODEL = "gemini-2.5-flash";
const RETIRED_GEMINI_MODEL_PATTERN = /^gemini-1\.5(?:-|$)/i;
const MAX_ASSISTANT_GEMINI_MODEL_CANDIDATES = 4;

export function resolveAssistantGeminiModels(env: NodeJS.ProcessEnv = process.env): string[] {
  const configured = (env.SAVE_GEMINI_PROXY_MODELS ?? "")
    .split(",")
    .map((item) => item.trim().replace(/^models\//i, "").trim())
    .filter((item) => item.length > 0 && !RETIRED_GEMINI_MODEL_PATTERN.test(item));
  const models: string[] = [];
  const seen = new Set<string>();
  const tryAdd = (candidate: string, reserveFallbackSlot: boolean): void => {
    if (seen.has(candidate)) return;
    const limit =
      reserveFallbackSlot
      && candidate !== ASSISTANT_GEMINI_FALLBACK_MODEL
      && !seen.has(ASSISTANT_GEMINI_FALLBACK_MODEL)
        ? MAX_ASSISTANT_GEMINI_MODEL_CANDIDATES - 1
        : MAX_ASSISTANT_GEMINI_MODEL_CANDIDATES;
    if (models.length >= limit) return;
    seen.add(candidate);
    models.push(candidate);
  };
  for (const candidate of configured) {
    tryAdd(candidate, true);
  }
  for (const candidate of ASSISTANT_GEMINI_DEFAULT_MODELS) {
    tryAdd(candidate, true);
  }
  tryAdd(ASSISTANT_GEMINI_FALLBACK_MODEL, false);
  return models;
}

export function resolveAssistantGeminiModel(env: NodeJS.ProcessEnv = process.env): string {
  return resolveAssistantGeminiModels(env)[0] ?? ASSISTANT_GEMINI_FALLBACK_MODEL;
}

export function resolveAssistantGeminiApiKey(env: NodeJS.ProcessEnv = process.env): string | undefined {
  const key =
    env.GEMINI_API_KEY?.trim()
    || env.GOOGLE_GEMINI_API_KEY?.trim()
    || env.GOOGLE_AI_API_KEY?.trim();
  return key || undefined;
}

function wantsTaxiCard(query: string): boolean {
  return /(司機卡|司机卡|計程車|计程车|打車|打车|滴滴|地址卡|給司機|给司机|\btaxi\b|\bdriver\b|\bcab\b|\bdidi\b)/iu.test(
    query,
  );
}

function wantsVisitedOnly(query: string): boolean {
  return /(去過|去过|吃過|吃过|已經去|已经去|\bvisited\b|been to)/iu.test(query);
}

function wantsUnvisitedOnly(query: string): boolean {
  return /(沒去過|没去过|還沒去|还没去|想去|未去|\bunvisited\b|want to go|haven't been|not visited)/iu.test(
    query,
  );
}

function tokenizeQuery(query: string): string[] {
  const lowered = query.toLowerCase();
  const tokens = new Set<string>();
  for (const latin of lowered.match(/[a-z0-9]{2,}/g) ?? []) {
    tokens.add(latin);
  }
  const cjkRuns = lowered.match(/[\u4e00-\u9fff]{2,}/gu) ?? [];
  for (const run of cjkRuns) {
    tokens.add(run);
    for (let i = 0; i < run.length - 1; i += 1) {
      tokens.add(run.slice(i, i + 2));
    }
  }
  return [...tokens];
}

function placeSearchBlob(place: AssistantPlaceInput): string {
  return [
    place.name,
    place.address ?? "",
    place.city ?? "",
    place.category ?? "",
    place.note ?? "",
  ]
    .join(" ")
    .toLowerCase();
}

function scorePlaceForFallback(
  place: AssistantPlaceInput,
  tokens: string[],
  activeCity: string | undefined,
  queryLower: string,
): number {
  const blob = placeSearchBlob(place);
  let score = 0;
  const nameLower = place.name.toLowerCase();
  if (nameLower.length >= 2 && queryLower.includes(nameLower)) {
    score += 12;
  }
  for (const token of tokens) {
    if (nameLower.includes(token)) {
      score += 4;
    } else if (blob.includes(token)) {
      score += 2;
    }
  }
  if (activeCity && place.city && place.city.toLowerCase().includes(activeCity.toLowerCase())) {
    score += 1;
  }
  return score;
}

export function buildFallbackAssistantResponse(
  request: AssistantQueryRequest,
): AssistantQueryResponse {
  const detectedUrl = extractDetectedUrl(request.query);
  const taxiRequested = wantsTaxiCard(request.query);
  const unvisitedOnly = wantsUnvisitedOnly(request.query);
  const visitedOnly = !unvisitedOnly && wantsVisitedOnly(request.query);

  if (request.places.length === 0) {
    if (request.supportsGroundingSources && !detectedUrl) {
      return {
        answer: request.locale === "en"
          ? "I couldn’t verify nearby places on Google Maps. Try a city, neighborhood or landmark, or try again later."
          : "目前無法從 Google 地圖確認附近的地點。請告訴我城市、街區或地標，或稍後再試。",
        matchedPlaceIds: [], detectedUrl: null, taxiCard: null, mode: "fallback",
      };
    }
    const answer = request.locale === "en"
      ? (detectedUrl
        ? "I spotted a link in your message, and you don't have any saved places yet. Tap Save Link to extract and add it."
        : "You don't have any saved places yet. Save a few spots or paste a link first, and I'll help narrow them down.")
      : (detectedUrl
        ? "我偵測到你貼了一個連結，目前你的收藏清單還是空的，可以直接點「儲存連結」解析並加入地點。"
        : "你目前還沒有收藏任何地點，先存幾間想去的店或貼上連結，我就能幫你從清單中篩選推薦。");
    return {
      answer: clampChars(answer, ASSISTANT_ANSWER_MAX_CHARS),
      matchedPlaceIds: [],
      detectedUrl,
      taxiCard: null,
      mode: "fallback",
    };
  }

  let pool = request.places;
  if (visitedOnly) {
    pool = pool.filter((place) => place.status === "visited");
  } else if (unvisitedOnly) {
    pool = pool.filter((place) => place.status === "want_to_go");
  }

  if (pool.length === 0) {
    const answer = request.locale === "en"
      ? (visitedOnly
        ? "None of your saved places are marked as visited yet."
        : "You don't have any unvisited saved places left matching that filter.")
      : (visitedOnly
        ? "你目前還沒有標記為「已去過」的收藏地點。"
        : "你目前沒有符合條件的「還沒去過」收藏地點。");
    return {
      answer: clampChars(answer, ASSISTANT_ANSWER_MAX_CHARS),
      matchedPlaceIds: [],
      detectedUrl,
      taxiCard: null,
      mode: "fallback",
    };
  }

  const queryLower = request.query.toLowerCase();
  const tokens = tokenizeQuery(request.query);
  const scored = pool.map((place, index) => ({
    place,
    index,
    score: scorePlaceForFallback(place, tokens, request.city, queryLower),
  }));

  scored.sort((a, b) => b.score - a.score || a.index - b.index);
  const positiveMatches = scored.filter((item) => item.score > 0);
  const chosen = (positiveMatches.length > 0 ? positiveMatches : scored)
    .slice(0, Math.min(5, ASSISTANT_MAX_MATCHED_PLACE_IDS))
    .map((item) => item.place);

  const matchedPlaceIds = chosen.map((place) => place.id);

  let taxiCard: AssistantTaxiCard | null = null;
  if (taxiRequested && chosen.length > 0) {
    const target = chosen.find((place) => Boolean(place.address?.trim())) ?? chosen[0];
    if (target) {
      taxiCard = {
        placeId: target.id,
        localName: clampChars(target.name, 160),
        localAddress: clampChars(target.address || target.city || target.name, 300),
      };
    }
  }

  const names = chosen.slice(0, 3).map((place) => place.name).join("、");
  const namesEn = chosen.slice(0, 3).map((place) => place.name).join(", ");

  let answer: string;
  if (request.locale === "en") {
    if (taxiCard) {
      answer = `Prepared a driver card for ${taxiCard.localName} (${taxiCard.localAddress}) from your saved places.`;
    } else if (detectedUrl) {
      answer = positiveMatches.length > 0
        ? `Detected a link. From your saved places, closest matches: ${namesEn}.`
        : `Detected a link. You can save it directly, or browse your saved spots like ${namesEn}.`;
    } else if (positiveMatches.length > 0) {
      answer = `From your saved places, top matches are ${namesEn}. Tap any card below to view details or open on the map.`;
    } else {
      answer = `Here are ${chosen.length} spots from your saved list (${namesEn}). Add a city, dish, or vibe to narrow them down.`;
    }
  } else {
    if (taxiCard) {
      answer = `已從你的收藏清單整理好「${taxiCard.localName}」的司機地址卡（${taxiCard.localAddress}），上車直接出示或一鍵複製即可。`;
    } else if (detectedUrl) {
      answer = positiveMatches.length > 0
        ? `偵測到你貼了連結；另外在你已存的地點中，最相關的是：${names}。`
        : `偵測到你貼了連結，可直接儲存解析；目前收藏中也有 ${names} 可參考。`;
    } else if (positiveMatches.length > 0) {
      answer = `從你收藏的地點中，最符合條件的是：${names}。點擊下方卡片即可查看地址或在地圖開啟。`;
    } else {
      answer = `先從你的收藏中挑出 ${chosen.length} 個地點（${names}）。可以補充城市、預算或忌口條件讓我更精準篩選。`;
    }
  }

  return {
    answer: clampChars(answer, ASSISTANT_ANSWER_MAX_CHARS),
    matchedPlaceIds,
    detectedUrl,
    taxiCard,
    mode: "fallback",
  };
}

const MAINLAND_CHINA_CITY_PATTERN =
  /(上海|北京|深圳|廣州|广州|成都|杭州|南京|蘇州|苏州|重慶|重庆|西安|武漢|武汉|廈門|厦门|長沙|长沙|青島|青岛|天津|大連|大连|昆明|三亞|三亚|哈爾濱|哈尔滨|珠海|福州|無錫|无锡|寧波|宁波|中國大陸|中国大陆|大陸|大陆|\bshanghai\b|\bbeijing\b|\bshenzhen\b|\bguangzhou\b|\bchengdu\b|\bhangzhou\b|\bnanjing\b|\bsuzhou\b|\bchongqing\b|\bxi'?an\b|\bwuhan\b|\bxiamen\b|\bchangsha\b|\bqingdao\b|\btianjin\b|\bdalian\b|\bkunming\b|\bsanya\b|\bharbin\b|\bzhuhai\b|\bfuzhou\b|\bmainland\s+china\b)/iu;

const NON_MAINLAND_CITY_ANCHORS: ReadonlyArray<{
  pattern: RegExp;
  canonicalKey: string;
  latLng: AssistantLatLng;
}> = [
  { pattern: /(台北|臺北|\btaipei\b)/iu, canonicalKey: "taipei", latLng: { latitude: 25.0330, longitude: 121.5654 } },
  { pattern: /(新北|\bnew\s+taipei\b)/iu, canonicalKey: "new_taipei", latLng: { latitude: 25.0120, longitude: 121.4657 } },
  { pattern: /(台中|臺中|\btaichung\b)/iu, canonicalKey: "taichung", latLng: { latitude: 24.1477, longitude: 120.6736 } },
  { pattern: /(台南|臺南|\btainan\b)/iu, canonicalKey: "tainan", latLng: { latitude: 22.9997, longitude: 120.2270 } },
  { pattern: /(高雄|\bkaohsiung\b)/iu, canonicalKey: "kaohsiung", latLng: { latitude: 22.6273, longitude: 120.3014 } },
  { pattern: /(桃園|桃园|\btaoyuan\b)/iu, canonicalKey: "taoyuan", latLng: { latitude: 24.9936, longitude: 121.3010 } },
  { pattern: /(新竹|\bhsinchu\b)/iu, canonicalKey: "hsinchu", latLng: { latitude: 24.8138, longitude: 120.9675 } },
  { pattern: /(花蓮|花莲|\bhualien\b)/iu, canonicalKey: "hualien", latLng: { latitude: 23.9872, longitude: 121.6015 } },
  { pattern: /(宜蘭|宜兰|\byilan\b)/iu, canonicalKey: "yilan", latLng: { latitude: 24.7570, longitude: 121.7533 } },
  { pattern: /(基隆|\bkeelung\b)/iu, canonicalKey: "keelung", latLng: { latitude: 25.1276, longitude: 121.7392 } },
  { pattern: /(台灣|臺灣|台湾|\btaiwan\b)/iu, canonicalKey: "taiwan", latLng: { latitude: 25.0330, longitude: 121.5654 } },
  { pattern: /(東京|东京|\btokyo\b)/iu, canonicalKey: "tokyo", latLng: { latitude: 35.6762, longitude: 139.6503 } },
  { pattern: /(大阪|\bosaka\b)/iu, canonicalKey: "osaka", latLng: { latitude: 34.6937, longitude: 135.5023 } },
  { pattern: /(京都|\bkyoto\b)/iu, canonicalKey: "kyoto", latLng: { latitude: 35.0116, longitude: 135.7681 } },
  { pattern: /(福岡|福冈|\bfukuoka\b)/iu, canonicalKey: "fukuoka", latLng: { latitude: 33.5902, longitude: 130.4017 } },
  { pattern: /(札幌|\bsapporo\b)/iu, canonicalKey: "sapporo", latLng: { latitude: 43.0618, longitude: 141.3545 } },
  { pattern: /(沖繩|冲绳|\bokinawa\b)/iu, canonicalKey: "okinawa", latLng: { latitude: 26.2124, longitude: 127.6809 } },
  { pattern: /(首爾|首尔|\bseoul\b)/iu, canonicalKey: "seoul", latLng: { latitude: 37.5665, longitude: 126.9780 } },
  { pattern: /(釜山|\bbusan\b)/iu, canonicalKey: "busan", latLng: { latitude: 35.1796, longitude: 129.0756 } },
  { pattern: /(香港|\bhong\s*kong\b)/iu, canonicalKey: "hong_kong", latLng: { latitude: 22.3193, longitude: 114.1694 } },
  { pattern: /(澳門|澳门|\bmacau\b|\bmacao\b)/iu, canonicalKey: "macau", latLng: { latitude: 22.1987, longitude: 113.5439 } },
  { pattern: /(新加坡|\bsingapore\b)/iu, canonicalKey: "singapore", latLng: { latitude: 1.3521, longitude: 103.8198 } },
  { pattern: /(曼谷|\bbangkok\b)/iu, canonicalKey: "bangkok", latLng: { latitude: 13.7563, longitude: 100.5018 } },
  { pattern: /(倫敦|伦敦|\blondon\b)/iu, canonicalKey: "london", latLng: { latitude: 51.5074, longitude: -0.1278 } },
  { pattern: /(巴黎|\bparis\b)/iu, canonicalKey: "paris", latLng: { latitude: 48.8566, longitude: 2.3522 } },
  { pattern: /(紐約|纽约|\bnew\s+york\b|\bnyc\b)/iu, canonicalKey: "new_york", latLng: { latitude: 40.7128, longitude: -74.0060 } },
  { pattern: /(舊金山|旧金山|\bsan\s+francisco\b)/iu, canonicalKey: "san_francisco", latLng: { latitude: 37.7749, longitude: -122.4194 } },
  { pattern: /(洛杉磯|洛杉矶|\blos\s+angeles\b)/iu, canonicalKey: "los_angeles", latLng: { latitude: 34.0522, longitude: -118.2437 } },
];

const MAINLAND_CHINA_CITY_ANCHORS: ReadonlyArray<{
  pattern: RegExp;
  canonicalKey: string;
  latLng: AssistantLatLng;
}> = [
  { pattern: /(上海|\bshanghai\b)/iu, canonicalKey: "shanghai", latLng: { latitude: 31.2304, longitude: 121.4737 } },
  { pattern: /(北京|\bbeijing\b)/iu, canonicalKey: "beijing", latLng: { latitude: 39.9042, longitude: 116.4074 } },
  { pattern: /(深圳|\bshenzhen\b)/iu, canonicalKey: "shenzhen", latLng: { latitude: 22.5431, longitude: 114.0579 } },
  { pattern: /(廣州|广州|\bguangzhou\b)/iu, canonicalKey: "guangzhou", latLng: { latitude: 23.1291, longitude: 113.2644 } },
  { pattern: /(成都|\bchengdu\b)/iu, canonicalKey: "chengdu", latLng: { latitude: 30.5728, longitude: 104.0668 } },
  { pattern: /(杭州|\bhangzhou\b)/iu, canonicalKey: "hangzhou", latLng: { latitude: 30.2741, longitude: 120.1551 } },
  { pattern: /(南京|\bnanjing\b)/iu, canonicalKey: "nanjing", latLng: { latitude: 32.0603, longitude: 118.7969 } },
  { pattern: /(蘇州|苏州|\bsuzhou\b)/iu, canonicalKey: "suzhou", latLng: { latitude: 31.2989, longitude: 120.5853 } },
  { pattern: /(重慶|重庆|\bchongqing\b)/iu, canonicalKey: "chongqing", latLng: { latitude: 29.5630, longitude: 106.5516 } },
  { pattern: /(西安|\bxi'?an\b)/iu, canonicalKey: "xian", latLng: { latitude: 34.3416, longitude: 108.9398 } },
  { pattern: /(武漢|武汉|\bwuhan\b)/iu, canonicalKey: "wuhan", latLng: { latitude: 30.5928, longitude: 114.3055 } },
  { pattern: /(廈門|厦门|\bxiamen\b)/iu, canonicalKey: "xiamen", latLng: { latitude: 24.4798, longitude: 118.0894 } },
];

const ALL_CITY_ANCHORS = [
  ...NON_MAINLAND_CITY_ANCHORS,
  ...MAINLAND_CHINA_CITY_ANCHORS,
];

function findNonMainlandCityAnchor(text: string | undefined): {
  pattern: RegExp;
  canonicalKey: string;
  latLng: AssistantLatLng;
} | undefined {
  if (!text) return undefined;
  return NON_MAINLAND_CITY_ANCHORS.find((entry) => entry.pattern.test(text));
}

function findAnyCityAnchor(text: string | undefined): {
  pattern: RegExp;
  canonicalKey: string;
  latLng: AssistantLatLng;
} | undefined {
  if (!text) return undefined;
  return ALL_CITY_ANCHORS.find((entry) => entry.pattern.test(text));
}

export function isInsideMainlandChinaAssistantCoords(latitude: number, longitude: number): boolean {
  return isInsideMainlandChinaCoords(latitude, longitude);
}

function isMainlandChinaPlace(place: AssistantPlaceInput): boolean {
  const locationText = [place.city, place.address].filter(Boolean).join(" ");
  if (locationText) {
    if (findNonMainlandCityAnchor(locationText)) return false;
    if (MAINLAND_CHINA_CITY_PATTERN.test(locationText)) return true;
  }
  if (place.latitude !== undefined && place.longitude !== undefined) {
    return isInsideMainlandChinaAssistantCoords(place.latitude, place.longitude);
  }
  return false;
}

function computePlacesCentroid(places: readonly AssistantPlaceInput[]): AssistantLatLng | undefined {
  let sumLat = 0;
  let sumLng = 0;
  let count = 0;
  for (const place of places) {
    if (place.latitude === undefined || place.longitude === undefined) continue;
    sumLat += place.latitude;
    sumLng += place.longitude;
    count += 1;
  }
  if (count === 0) return undefined;
  return {
    latitude: Number((sumLat / count).toFixed(6)),
    longitude: Number((sumLng / count).toFixed(6)),
  };
}

export function isMainlandChinaAssistantQuery(request: AssistantQueryRequest): boolean {
  const queryHasMainland = MAINLAND_CHINA_CITY_PATTERN.test(request.query);
  const queryNonMainland = findNonMainlandCityAnchor(request.query);
  if (queryHasMainland && !queryNonMainland) return true;
  if (queryNonMainland && !queryHasMainland) return false;

  if (request.city) {
    const cityNonMainland = findNonMainlandCityAnchor(request.city);
    if (MAINLAND_CHINA_CITY_PATTERN.test(request.city) && !cityNonMainland) return true;
    if (cityNonMainland) return false;
  }

  let mainlandCount = 0;
  let nonMainlandCount = 0;
  for (const place of request.places) {
    if (isMainlandChinaPlace(place)) {
      mainlandCount += 1;
    } else if (
      (place.latitude !== undefined && place.longitude !== undefined)
      || Boolean(findNonMainlandCityAnchor([place.city, place.address].filter(Boolean).join(" ")))
    ) {
      nonMainlandCount += 1;
    }
  }
  if (mainlandCount > 0 && nonMainlandCount === 0) return true;
  if (mainlandCount > nonMainlandCount) return true;
  return false;
}

export function resolveAssistantGroundingConfig(
  request: AssistantQueryRequest,
): AssistantGroundingConfig {
  // Google Maps grounding terms require clients to render source attribution;
  // gate strictly on explicit client opt-in so older builds never receive unattributed Maps grounding.
  // Enabled globally across all cities (including Mainland China, Taipei, Japan, Korea, etc.).
  if (request.supportsGroundingSources !== true) {
    return { enableGoogleMaps: false };
  }

  const queryAnchor = findAnyCityAnchor(request.query);
  if (queryAnchor) {
    const matchingPlaces = request.places.filter((place) =>
      queryAnchor.pattern.test([place.city, place.address, place.name].filter(Boolean).join(" ")),
    );
    return {
      enableGoogleMaps: true,
      latLng: computePlacesCentroid(matchingPlaces) ?? queryAnchor.latLng,
    };
  }

  if (request.nearby && request.places.length === 0) {
    return { enableGoogleMaps: true, latLng: request.nearby };
  }

  if (request.city) {
    const cityAnchor = findAnyCityAnchor(request.city);
    const cityLower = request.city.toLowerCase();
    const matchingPlaces = request.places.filter((place) =>
      (place.city && place.city.toLowerCase().includes(cityLower))
      || (cityAnchor !== undefined && cityAnchor.pattern.test([place.city, place.address].filter(Boolean).join(" "))),
    );
    const latLng = computePlacesCentroid(matchingPlaces) ?? cityAnchor?.latLng;
    return {
      enableGoogleMaps: true,
      ...(latLng ? { latLng } : {}),
    };
  }

  const overallCentroid = computePlacesCentroid(request.places);
  if (overallCentroid) {
    return { enableGoogleMaps: true, latLng: overallCentroid };
  }

  // Infer anchor from the most common saved place city when coordinates are absent.
  const counts = new Map<string, { count: number; latLng: AssistantLatLng }>();
  for (const place of request.places) {
    const anchor = findAnyCityAnchor([place.city, place.address].filter(Boolean).join(" "));
    if (!anchor) continue;
    const entry = counts.get(anchor.canonicalKey);
    if (entry) entry.count += 1;
    else counts.set(anchor.canonicalKey, { count: 1, latLng: anchor.latLng });
  }
  let topLatLng: AssistantLatLng | undefined;
  let topCount = 0;
  for (const entry of counts.values()) {
    if (entry.count > topCount) {
      topCount = entry.count;
      topLatLng = entry.latLng;
    }
  }
  return {
    enableGoogleMaps: true,
    ...(topLatLng ? { latLng: topLatLng } : {}),
  };
}

export function sanitizeGroundingPlaces(rawPlaces: unknown): AssistantGroundingPlace[] {
  if (!Array.isArray(rawPlaces)) return [];
  const out: AssistantGroundingPlace[] = [];
  const seenKeys = new Set<string>();
  for (const item of rawPlaces) {
    if (!item || typeof item !== "object" || Array.isArray(item)) continue;
    const obj = item as Record<string, unknown>;
    const title = optionalStringField(obj.title, 160);
    const uri = normalizeGoogleMapsUrl(obj.uri);
    if (!title || !uri) continue;
    const placeId = extractCanonicalGooglePlaceId(obj.placeId) ?? undefined;
    const dedupKey = placeId ? `pid:${placeId}` : `uri:${uri}`;
    if (seenKeys.has(dedupKey)) continue;
    seenKeys.add(dedupKey);
    out.push({ title, uri, ...(placeId ? { placeId } : {}) });
    if (out.length >= ASSISTANT_MAX_GROUNDING_PLACES) break;
  }
  return out;
}

export function extractGroundingPlacesFromGeminiResponse(outer: unknown): AssistantGroundingPlace[] {
  if (!outer || typeof outer !== "object" || Array.isArray(outer)) return [];
  const root = outer as {
    candidates?: Array<{
      groundingMetadata?: {
        groundingChunks?: Array<{
          maps?: { title?: unknown; uri?: unknown; placeId?: unknown };
        }>;
      };
    }>;
  };
  const chunks = root.candidates?.[0]?.groundingMetadata?.groundingChunks;
  if (!Array.isArray(chunks)) return [];
  const mapEntries: Array<{ title?: unknown; uri?: unknown; placeId?: unknown }> = [];
  for (const chunk of chunks) {
    if (chunk?.maps && typeof chunk.maps === "object") {
      mapEntries.push(chunk.maps);
    }
  }
  return sanitizeGroundingPlaces(mapEntries);
}

export function stripAssistantMarkdownNoise(raw: string): string {
  return raw
    .replace(/^[ \t]*#{1,6}[ \t]+/gm, "")
    .replace(/^[ \t]*\*[ \t]+/gm, "• ")
    .replace(/\*\*([^*\r\n]+?)\*\*/g, "$1")
    .replace(/__([^_\r\n]+?)__/g, "$1")
    .replace(/`([^`\r\n]+?)`/g, "$1")
    .replace(/(^|[\s(（「【])\*([^*\s\r\n][^*\r\n]*?)\*(?=[\s)）」】.,!?:;，。！？：；]|$)/g, "$1$2")
    .replace(/\*\*/g, "");
}

export function sanitizeAssistantModelOutput(
  parsed: unknown,
  request: AssistantQueryRequest,
  model: string,
  groundingPlaces: readonly AssistantGroundingPlace[] = [],
): AssistantQueryResponse | null {
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
  const raw = parsed as Record<string, unknown>;
  if (typeof raw.answer !== "string") return null;
  const answer = clampChars(stripAssistantMarkdownNoise(raw.answer), ASSISTANT_ANSWER_MAX_CHARS);
  if (!answer || looksLikeLeakedJsonInAnswer(answer)) return null;

  const placeById = new Map(request.places.map((place) => [place.id, place]));

  const matchedPlaceIds: string[] = [];
  const seen = new Set<string>();
  if (Array.isArray(raw.matchedPlaceIds)) {
    for (const candidate of raw.matchedPlaceIds) {
      if (typeof candidate !== "string") continue;
      const id = candidate.trim();
      if (!placeById.has(id) || seen.has(id)) continue;
      seen.add(id);
      matchedPlaceIds.push(id);
      if (matchedPlaceIds.length >= ASSISTANT_MAX_MATCHED_PLACE_IDS) break;
    }
  }

  let taxiCard: AssistantTaxiCard | null = null;
  if (raw.taxiCard && typeof raw.taxiCard === "object" && !Array.isArray(raw.taxiCard)) {
    const card = raw.taxiCard as Record<string, unknown>;
    const placeId = typeof card.placeId === "string" ? card.placeId.trim() : "";
    const groundedPlace = placeId ? placeById.get(placeId) : undefined;
    if (groundedPlace) {
      const localName =
        optionalStringField(card.localName, 160) ?? clampChars(groundedPlace.name, 160);
      const localAddress =
        optionalStringField(card.localAddress, 300)
        ?? optionalStringField(groundedPlace.address, 300)
        ?? optionalStringField(groundedPlace.city, 300)
        ?? localName;
      if (localName && localAddress) {
        taxiCard = { placeId: groundedPlace.id, localName, localAddress };
        if (!seen.has(groundedPlace.id)) {
          if (matchedPlaceIds.length >= ASSISTANT_MAX_MATCHED_PLACE_IDS) {
            matchedPlaceIds[ASSISTANT_MAX_MATCHED_PLACE_IDS - 1] = groundedPlace.id;
          } else {
            matchedPlaceIds.push(groundedPlace.id);
          }
          seen.add(groundedPlace.id);
        }
      }
    }
  }

  const sanitizedGrounding = sanitizeGroundingPlaces(groundingPlaces);

  return {
    answer,
    matchedPlaceIds,
    detectedUrl: extractDetectedUrl(request.query),
    taxiCard,
    ...(sanitizedGrounding.length > 0 ? { groundingPlaces: sanitizedGrounding } : {}),
    mode: "gemini",
    model,
  };
}

export type AssistantGeminiPayloadOptions = {
  disableThinking?: boolean;
  model?: string;
};

export function buildGeminiAssistantPayload(
  request: AssistantQueryRequest,
  grounding: AssistantGroundingConfig = { enableGoogleMaps: false },
  options: AssistantGeminiPayloadOptions = {},
): Record<string, unknown> {
  const disableThinking = options.disableThinking ?? true;
  const languageHint = request.locale === "en"
    ? "Respond concisely in English (<= 1150 characters)."
    : "Respond concisely in Traditional Chinese (繁體中文, <= 1150 characters).";

  const antiAllEatingRule = grounding.enableGoogleMaps
    ? "- Anti-all-eating human-paced rhythm: NEVER plan an all-eating marathon! Cap main meals at a maximum of 2 per day (Lunch + Dinner, plus at most 1 cafe/dessert/bar stop) and NEVER schedule consecutive heavy meals back-to-back. Always interleave non-food saved places (`spot`, `shop`, `culture`, `view`, `bar`, `cafe`) between meals. When the user's saved places in that city are food-heavy, weave in real Google Maps-grounded walkable neighborhood strolls, streets, parks, independent shops, or galleries along the exact same route — clearly distinguishing saved places from nearby walk/activity suggestions — instead of stuffing 5 restaurants into one day."
    : "- Anti-all-eating human-paced rhythm: NEVER plan an all-eating marathon! Cap main meals at a maximum of 2 per day (Lunch + Dinner, plus at most 1 cafe/dessert/bar stop) and NEVER schedule consecutive heavy meals back-to-back. Always interleave non-food saved places (`spot`, `shop`, `culture`, `view`, `bar`, `cafe`) between meals. When the user's saved places in that city are food-heavy, suggest a generic walkable neighborhood stroll or unhurried break between meals (or note that the saved list is food-heavy) without inventing ungrounded venue names outside saved_places — instead of stuffing 5 restaurants into one day.";

  const itineraryAndChatRules = [
    "ITINERARY & MULTI-TURN PLANNING RULES:",
    "- Geographic clustering: Group each day tightly within ONE walkable neighborhood or 1–2 adjacent MRT/metro stops using each venue's latitude, longitude, and address. NEVER zig-zag across distant districts in the same day.",
    "- Strict meal-time & opening-hours realism: Respect every venue's `openingHours` and `category`. NEVER schedule heavy main-meal venues (fried rice, ramen, hotpot, steak, izakaya, dinner restaurants) for morning breakfast, and NEVER schedule daytime coffee shops/bakeries for late-night snacks (宵夜).",
    antiAllEatingRule,
    "- Natural daily pacing: NEVER force 5 slots when saved_places lacks true breakfast or late-night venues. Default to a realistic 3–4 stop flow per day (e.g., Lunch -> Walk/Shop/Culture -> Afternoon Cafe -> Dinner) matching actual venue types and opening hours, and briefly explain the geographic flow.",
    "- Multi-turn refinement: When prior conversation turns are provided, treat them as the active trip plan discussion and directly apply the user's latest feedback (swapping stops, slowing pace, switching neighborhoods, dropping late-night slots, or answering follow-up questions).",
    "- Clean plain-text formatting: NEVER emit raw Markdown syntax such as **bold**, __underline__, ### headings, or leading * bullet asterisks inside answer. Write clean, scannable plain prose using line breaks, numbered steps (1., 2.), or middots (・).",
  ];

  const systemText = grounding.enableGoogleMaps
    ? [
        "You are Savvy AI, a travel-list assistant combining the user's saved_places vault with live Google Maps grounding.",
        "GROUNDING RULES:",
        ...(request.places.length === 0 ? [
          "Discover restaurants and places directly with Google Maps. Only recommend venues supported by Maps results. Never require prior saves. Return matchedPlaceIds: [] and taxiCard: null.",
          "Use the area named in the question first, then the supplied Maps location, activeCity or user-provided area in history. If no area is known, ask which city or neighborhood to search. Never guess the user's location.",
        ] : []),
        "1. Prioritize relevant venues from saved_places first and reference them in matchedPlaceIds using ONLY exact `id` values from saved_places.",
        "2. Use Google Maps grounding to enrich saved places with live opening hours, review highlights, standout dishes, and relevant nearby recommendations when helpful.",
        "3. NEVER invent fake IDs in matchedPlaceIds or taxiCard.placeId; every ID in matchedPlaceIds and taxiCard MUST exist in saved_places.",
        "4. Only populate `taxiCard` when the user asks for a driver/taxi/address card; its `placeId` MUST come from saved_places.",
        ...itineraryAndChatRules,
        languageHint,
        "Return strict raw JSON (no markdown fences) matching: {\"answer\": string, \"matchedPlaceIds\": string[], \"taxiCard\": {\"placeId\": string, \"localName\": string, \"localAddress\": string} | null}.",
      ].join("\n")
    : [
        "You are Savvy AI, a grounded travel-list assistant.",
        "STRICT GROUNDING RULES:",
        "1. You may ONLY recommend, mention, or return places that exist in the provided saved_places array, referenced by their exact `id`.",
        "2. NEVER invent venue names, addresses, branches, phone numbers, or coordinates outside saved_places.",
        "3. Answer situational questions (who/elders/kids/vibe/spicy/city/category/want_to_go vs visited/route order among saved places/driver taxi card).",
        "4. If no saved place matches, say so honestly and return matchedPlaceIds: [].",
        "5. Only populate `taxiCard` when the user asks for a driver/taxi/address card; its `placeId` MUST come from saved_places.",
        ...itineraryAndChatRules,
        languageHint,
        "Return strict JSON matching: {\"answer\": string, \"matchedPlaceIds\": string[], \"taxiCard\": {\"placeId\": string, \"localName\": string, \"localAddress\": string} | null}.",
      ].join("\n");

  const userPayload = {
    query: request.query,
    locale: request.locale,
    activeCity: request.city ?? null,
    saved_places: request.places.map((place) => ({
      id: place.id,
      name: place.name,
      address: place.address ?? null,
      city: place.city ?? null,
      category: place.category ?? null,
      status: place.status,
      openingHours: place.openingHours ?? null,
      latitude: place.latitude ?? null,
      longitude: place.longitude ?? null,
      note: place.note ?? null,
    })),
  };

  const contents: Array<{ role: "user" | "model"; parts: Array<{ text: string }> }> = [];
  if (request.history && request.history.length > 0) {
    for (const turn of request.history) {
      const geminiRole: "user" | "model" = turn.role === "assistant" ? "model" : "user";
      if (contents.length === 0 && geminiRole === "model") {
        continue;
      }
      const previous = contents[contents.length - 1];
      if (previous && previous.role === geminiRole) {
        previous.parts.push({ text: turn.text });
      } else {
        contents.push({ role: geminiRole, parts: [{ text: turn.text }] });
      }
    }
  }
  const currentUserTurnText = JSON.stringify(userPayload);
  const lastTurn = contents[contents.length - 1];
  if (lastTurn && lastTurn.role === "user") {
    lastTurn.parts.push({ text: currentUserTurnText });
  } else {
    contents.push({ role: "user", parts: [{ text: currentUserTurnText }] });
  }

  const thinkingConfig = !disableThinking
    ? undefined
    : options.model?.startsWith("gemini-4-")
      ? { thinkingLevel: "low" }
      : { thinkingBudget: 0 };

  const payload: Record<string, unknown> = {
    systemInstruction: { parts: [{ text: systemText }] },
    contents,
    generationConfig: {
      temperature: 0.2,
      maxOutputTokens: 2048,
      candidateCount: 1,
      ...(thinkingConfig ? { thinkingConfig } : {}),
      // Gemini v1beta rejects responseMimeType: "application/json" combined with googleMaps tools on some model revisions.
      ...(grounding.enableGoogleMaps ? {} : { responseMimeType: "application/json" }),
    },
  };

  if (grounding.enableGoogleMaps) {
    payload.tools = [{ googleMaps: {} }];
    if (grounding.latLng) {
      payload.toolConfig = {
        retrievalConfig: {
          latLng: {
            latitude: grounding.latLng.latitude,
            longitude: grounding.latLng.longitude,
          },
        },
      };
    }
  }

  return payload;
}

const JSON_ENVELOPE_KEY_PATTERN = /"(?:answer|matchedPlaceIds|taxiCard)"\s*:/;
const JSON_STRUCTURAL_ENVELOPE_KEY_PATTERN = /"(?:matchedPlaceIds|taxiCard)"\s*:/;
const FENCED_JSON_BLOCK_PATTERN = /```(?:json)?\s*([\s\S]*?)```/i;

export function looksLikeJsonEnvelope(text: string): boolean {
  const trimmed = text.trim();
  if (!trimmed) return false;
  if (trimmed.startsWith("{") || trimmed.startsWith("[") || /^```/i.test(trimmed)) return true;
  if (JSON_ENVELOPE_KEY_PATTERN.test(trimmed)) return true;
  return false;
}

/// Narrower check for an already-parsed `raw.answer` string so valid natural
/// language quoting `"answer":` is preserved while nested JSON envelopes/fences
/// are still rejected (INV-E2).
function looksLikeLeakedJsonInAnswer(answer: string): boolean {
  const trimmed = answer.trim();
  if (!trimmed) return false;
  if (trimmed.startsWith("{") || trimmed.startsWith("[") || /^```(?:json)?\b/i.test(trimmed)) return true;
  if (JSON_STRUCTURAL_ENVELOPE_KEY_PATTERN.test(trimmed)) return true;
  return false;
}

function escapeLiteralControlCharsInJsonStrings(raw: string): string {
  let out = "";
  let inString = false;
  let escaped = false;
  for (let i = 0; i < raw.length; i += 1) {
    const ch = raw[i]!;
    if (!inString) {
      out += ch;
      if (ch === "\"") {
        inString = true;
      }
      continue;
    }
    if (escaped) {
      out += ch;
      escaped = false;
      continue;
    }
    if (ch === "\\") {
      out += ch;
      escaped = true;
      continue;
    }
    if (ch === "\"") {
      out += ch;
      inString = false;
      continue;
    }
    if (ch === "\n") {
      out += "\\n";
    } else if (ch === "\r") {
      out += "\\r";
    } else if (ch === "\t") {
      out += "\\t";
    } else if (ch.charCodeAt(0) < 0x20) {
      // Drop other raw ASCII control characters inside string literals.
    } else {
      out += ch;
    }
  }
  return out;
}

function tryParseJsonObjectWithRepair(candidate: string): Record<string, unknown> | null {
  const trimmed = candidate.trim();
  if (!trimmed) return null;
  const attempts = [trimmed, escapeLiteralControlCharsInJsonStrings(trimmed)];
  for (const attempt of attempts) {
    try {
      const parsed = JSON.parse(attempt);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        return parsed as Record<string, unknown>;
      }
    } catch {
      // Try next candidate/repair strategy.
    }
  }
  return null;
}

function unescapeJsonFragment(fragment: string): string {
  return fragment.replace(
    /\\(u[0-9a-fA-F]{4}|["\\/bfnrt])/g,
    (_match, code: string) => {
      switch (code) {
        case "\"": return "\"";
        case "\\": return "\\";
        case "/": return "/";
        case "b": return "\b";
        case "f": return "\f";
        case "n": return "\n";
        case "r": return "\r";
        case "t": return "\t";
        default:
          if (code.startsWith("u")) {
            return String.fromCharCode(parseInt(code.slice(1), 16));
          }
          return code;
      }
    },
  );
}

function extractFallbackFieldsFromBrokenJsonEnvelope(
  raw: string,
): { answer: string; matchedPlaceIds: string[]; taxiCard: null } | null {
  const answerMatch = raw.match(/"answer"\s*:\s*"/);
  if (!answerMatch || answerMatch.index === undefined) return null;
  const valueStart = answerMatch.index + answerMatch[0].length;
  const rest = raw.slice(valueStart);

  // Locate the boundary before the next JSON envelope field or closing brace,
  // even when Gemini emitted unescaped quotes or truncated before the final brace.
  const fieldBoundary = rest.search(/"\s*,\s*"(?:matchedPlaceIds|taxiCard)"\s*:/);
  let rawAnswerSlice: string;
  if (fieldBoundary >= 0) {
    rawAnswerSlice = rest.slice(0, fieldBoundary);
  } else {
    const endBraceBoundary = rest.search(/"\s*}\s*(?:```)?\s*$/);
    rawAnswerSlice = endBraceBoundary >= 0
      ? rest.slice(0, endBraceBoundary)
      : rest.replace(/["}\s`]+$/, "");
  }

  const answer = unescapeJsonFragment(rawAnswerSlice).trim();
  if (!answer || looksLikeLeakedJsonInAnswer(answer)) return null;

  const matchedPlaceIds: string[] = [];
  const idsMatch = raw.match(/"matchedPlaceIds"\s*:\s*\[([\s\S]*?)(?:\]|$)/);
  if (idsMatch?.[1]) {
    const idTokenPattern = /"([^"\\\r\n]{1,128})"/g;
    let token: RegExpExecArray | null;
    while ((token = idTokenPattern.exec(idsMatch[1])) !== null) {
      const id = token[1]!.trim();
      if (id) matchedPlaceIds.push(id);
    }
  }

  return { answer, matchedPlaceIds, taxiCard: null };
}

export function parseGeminiCandidateResponse(
  rawBody: string,
  groundingEnabled: boolean,
): { parsed: unknown; groundingPlaces: AssistantGroundingPlace[] } {
  const outer = JSON.parse(rawBody) as {
    candidates?: Array<{ content?: { parts?: Array<{ text?: unknown; thought?: unknown }> } }>;
  };
  const groundingPlaces = groundingEnabled
    ? extractGroundingPlacesFromGeminiResponse(outer)
    : [];
  const parts = outer.candidates?.[0]?.content?.parts;
  if (!Array.isArray(parts)) return { parsed: null, groundingPlaces };
  const text = parts
    .filter((part) => !part?.thought && typeof part?.text === "string")
    .map((part) => part.text as string)
    .join("")
    .trim();
  if (!text) return { parsed: null, groundingPlaces };

  // 1. Collect JSON candidates: stripped outer fences, any embedded ```json``` block, and { ... } slice.
  const cleaned = text.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/i, "").trim();
  const candidates: string[] = [cleaned];
  const fencedMatch = text.match(FENCED_JSON_BLOCK_PATTERN);
  if (fencedMatch?.[1]) {
    candidates.push(fencedMatch[1].trim());
  }
  for (const source of [fencedMatch?.[1] ?? "", cleaned]) {
    const firstBrace = source.indexOf("{");
    const lastBrace = source.lastIndexOf("}");
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      candidates.push(source.slice(firstBrace, lastBrace + 1));
    }
  }

  for (const candidate of candidates) {
    const parsedObj = tryParseJsonObjectWithRepair(candidate);
    if (parsedObj) {
      return { parsed: parsedObj, groundingPlaces };
    }
  }

  // 2. If the output looks like a broken/truncated JSON envelope, attempt clean field extraction.
  // HARD INVARIANT: NEVER return raw JSON envelope text ("matchedPlaceIds", "taxiCard", {"answer":) in answer.
  const envelopeSource = fencedMatch?.[1]?.trim() || cleaned;
  if (looksLikeJsonEnvelope(text) || looksLikeJsonEnvelope(cleaned)) {
    const extracted = extractFallbackFieldsFromBrokenJsonEnvelope(envelopeSource);
    if (extracted) {
      return { parsed: extracted, groundingPlaces };
    }
    throw new Error("Invalid Gemini JSON envelope");
  }

  if (!groundingEnabled) {
    throw new Error("Invalid Gemini JSON payload");
  }

  // 3. Only when Google Maps grounding returns genuinely clean natural-language prose
  // (never a JSON envelope), preserve the grounded answer and Maps chunks.
  return {
    parsed: { answer: cleaned, matchedPlaceIds: [], taxiCard: null },
    groundingPlaces,
  };
}

async function readBoundedText(response: Response, maxBytes: number): Promise<string> {
  if (!response.body) return "";
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        throw new Error("Gemini assistant response exceeded size limit");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  return Buffer.concat(chunks, total).toString("utf8");
}

export type AssistantGeminiTelemetryEvent = {
  model: string;
  outcome: "success" | "upstream_failure" | "transport_failure" | "invalid_response";
  upstreamStatus?: number;
  latencyMs: number;
};

export type ExecuteAssistantQueryOptions = {
  env?: NodeJS.ProcessEnv;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  consumeQuota?: () => RelatedPlaceSourcesQuotaResult;
  onTelemetry?: (event: AssistantGeminiTelemetryEvent) => Promise<void> | void;
};

export type AssistantEndpointResult =
  | { statusCode: 200; body: AssistantQueryResponse }
  | { statusCode: 400; body: { error: string } }
  | { statusCode: 429; body: { error: string; retry_after_seconds: number }; retryAfterSeconds: number };

const SAFE_ERROR_TOKEN_PATTERN = /^[A-Za-z0-9_.-]{1,64}$/;
const THINKING_CONFIG_ERROR_PATTERN = /\bthinking(?:_?(?:config|budget|level|mode))?\b/i;
const MODEL_FALLBACK_STATUSES = new Set([400, 402, 404, 429]);
const GROUNDING_RETRYABLE_STATUSES = new Set([400, 403, 404, 422]);

type SafeGeminiErrorInfo = {
  errorCode: string | null;
  isThinkingConfigError: boolean;
};

async function readSafeGeminiErrorInfo(response: Response): Promise<SafeGeminiErrorInfo> {
  if (!response.body) return { errorCode: null, isThinkingConfigError: false };
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  const maxBytes = 4_096;
  try {
    while (total < maxBytes) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      const remaining = maxBytes - total;
      const slice = value.byteLength > remaining ? value.subarray(0, remaining) : value;
      chunks.push(slice);
      total += slice.byteLength;
      if (value.byteLength > remaining) break;
    }
  } catch {
    return { errorCode: null, isThinkingConfigError: false };
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
  if (total === 0) return { errorCode: null, isThinkingConfigError: false };
  try {
    const parsed = JSON.parse(Buffer.concat(chunks, total).toString("utf8")) as {
      error?: { status?: unknown; code?: unknown; message?: unknown };
    };
    const isThinkingConfigError =
      typeof parsed?.error?.message === "string"
      && THINKING_CONFIG_ERROR_PATTERN.test(parsed.error.message);
    const rawStatus = typeof parsed?.error?.status === "string" ? parsed.error.status.trim() : "";
    if (rawStatus && SAFE_ERROR_TOKEN_PATTERN.test(rawStatus)) {
      return { errorCode: rawStatus, isThinkingConfigError };
    }
    const rawCode =
      typeof parsed?.error?.code === "number" || typeof parsed?.error?.code === "string"
        ? String(parsed.error.code).trim()
        : "";
    if (rawCode && SAFE_ERROR_TOKEN_PATTERN.test(rawCode)) {
      return { errorCode: rawCode, isThinkingConfigError };
    }
    return { errorCode: null, isThinkingConfigError };
  } catch {
    // Non-JSON or truncated error body; never log raw upstream error text.
  }
  return { errorCode: null, isThinkingConfigError: false };
}

export async function executeAssistantQuery(
  rawBody: unknown,
  options: ExecuteAssistantQueryOptions = {},
): Promise<AssistantEndpointResult> {
  let request: AssistantQueryRequest;
  try {
    request = normalizeAssistantQueryRequest(rawBody);
  } catch (error) {
    return {
      statusCode: 400,
      body: { error: error instanceof Error ? error.message : "Invalid assistant query" },
    };
  }

  if (options.consumeQuota) {
    const quota = options.consumeQuota();
    if (!quota.allowed) {
      return {
        statusCode: 429,
        retryAfterSeconds: quota.retryAfterSeconds,
        body: {
          error: "Too many assistant requests; please try again shortly",
          retry_after_seconds: quota.retryAfterSeconds,
        },
      };
    }
  }

  const env = options.env ?? process.env;
  const apiKey = resolveAssistantGeminiApiKey(env);
  const discovery = request.places.length === 0;
  if (!apiKey || (discovery && (!request.supportsGroundingSources || extractDetectedUrl(request.query)))) {
    if (!apiKey && request.places.length > 0) {
      console.warn("[assistant] gemini_api_key_missing");
    }
    return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
  }

  const models = resolveAssistantGeminiModels(env);
  const fetchImpl = options.fetchImpl ?? fetch;
  const timeoutMs = options.timeoutMs ?? ASSISTANT_GEMINI_TIMEOUT_MS;
  const startedAt = Date.now();
  const deadlineMs = startedAt + timeoutMs;

  const sendGeminiRequest = async (
    targetModel: string,
    groundingConfig: AssistantGroundingConfig,
    budgetMs: number,
    disableThinking = true,
  ): Promise<Response> => {
    const endpointUrl =
      `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(targetModel)}:generateContent?key=${encodeURIComponent(apiKey)}`;
    return fetchImpl(endpointUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "User-Agent": "Savvy backend assistant/1.0",
      },
      body: JSON.stringify(buildGeminiAssistantPayload(request, groundingConfig, { disableThinking, model: targetModel })),
      redirect: "manual",
      signal: AbortSignal.timeout(Math.max(500, budgetMs)),
    });
  };

  const initialGrounding = resolveAssistantGroundingConfig(request);
  let selectedModel = models[0] ?? ASSISTANT_GEMINI_FALLBACK_MODEL;
  let activeGrounding: AssistantGroundingConfig = initialGrounding;
  let upstream: Response | undefined;
  let groundingFallbackModel: string | undefined;
  let groundingFallback404Model: string | undefined;
  const thinkingRejectedModels = new Set<string>();

  for (let i = 0; i < models.length; i += 1) {
    const candidateModel = models[i]!;
    const hasNextModel = i + 1 < models.length;

    const remainingBeforeModel = deadlineMs - Date.now();
    if (i > 0 && remainingBeforeModel < 500) break;

    selectedModel = candidateModel;
    activeGrounding = initialGrounding;

    try {
      upstream = await sendGeminiRequest(candidateModel, activeGrounding, Math.max(500, remainingBeforeModel), true);
    } catch (error) {
      const errorName = error instanceof Error && SAFE_ERROR_TOKEN_PATTERN.test(error.name)
        ? error.name
        : "unknown";
      console.warn("[assistant] gemini_transport_error", {
        model: candidateModel,
        grounding: activeGrounding.enableGoogleMaps,
        errorName,
      });
      await options.onTelemetry?.({
        model: candidateModel,
        outcome: "transport_failure",
        latencyMs: Date.now() - startedAt,
      });
      return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
    }

    if (upstream.ok) {
      break;
    }

    if (upstream.status >= 300 && upstream.status < 400) {
      await upstream.body?.cancel().catch(() => {});
      console.warn("[assistant] gemini_upstream_error", {
        model: candidateModel,
        status: upstream.status,
        grounding: activeGrounding.enableGoogleMaps,
        errorCode: "REDIRECT",
      });
      break;
    }

    let errorInfo = await readSafeGeminiErrorInfo(upstream);
    console.warn("[assistant] gemini_upstream_error", {
      model: candidateModel,
      status: upstream.status,
      grounding: activeGrounding.enableGoogleMaps,
      errorCode: errorInfo.errorCode,
    });

    // If a model rejects thinkingConfig (400 mentioning thinking*, or any 400 when tools are absent),
    // strip thinkingConfig and retry the same model once before falling back so latency optimization never regresses.
    if (
      upstream.status === 400
      && (errorInfo.isThinkingConfigError || !activeGrounding.enableGoogleMaps)
    ) {
      thinkingRejectedModels.add(candidateModel);
      const remainingBeforeThinkingRetry = deadlineMs - Date.now();
      if (remainingBeforeThinkingRetry >= 500) {
        try {
          upstream = await sendGeminiRequest(
            candidateModel,
            activeGrounding,
            Math.max(500, remainingBeforeThinkingRetry),
            false,
          );
        } catch (error) {
          const errorName = error instanceof Error && SAFE_ERROR_TOKEN_PATTERN.test(error.name)
            ? error.name
            : "unknown";
          console.warn("[assistant] gemini_transport_error", {
            model: candidateModel,
            grounding: activeGrounding.enableGoogleMaps,
            errorName,
          });
          await options.onTelemetry?.({
            model: candidateModel,
            outcome: "transport_failure",
            latencyMs: Date.now() - startedAt,
          });
          return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
        }
        if (upstream.ok) {
          break;
        }
        if (upstream.status >= 300 && upstream.status < 400) {
          await upstream.body?.cancel().catch(() => {});
          console.warn("[assistant] gemini_upstream_error", {
            model: candidateModel,
            status: upstream.status,
            grounding: activeGrounding.enableGoogleMaps,
            errorCode: "REDIRECT",
          });
          break;
        }
        errorInfo = await readSafeGeminiErrorInfo(upstream);
        console.warn("[assistant] gemini_upstream_error", {
          model: candidateModel,
          status: upstream.status,
          grounding: activeGrounding.enableGoogleMaps,
          errorCode: errorInfo.errorCode,
        });
      }
    }

    if (activeGrounding.enableGoogleMaps && GROUNDING_RETRYABLE_STATUSES.has(upstream.status)) {
      if (upstream.status === 404) {
        groundingFallback404Model = candidateModel;
      } else if (!groundingFallbackModel) {
        groundingFallbackModel = candidateModel;
      }
    }

    // When a configured model returns 400/402/404/429 and a fallback model (such as gemini-3-flash-preview
    // or gemini-2.5-flash) is available, advance to the next candidate model while preserving Google Maps grounding.
    if (hasNextModel && MODEL_FALLBACK_STATUSES.has(upstream.status)) {
      continue;
    }

    break;
  }

  // Resilient no-tools retry: if Google Maps grounding failed across the candidate chain, retry once
  // without `tools` on the earliest viable model that rejected grounding (preferring 400/403/422 over 404).
  const noToolsRetryModel = groundingFallbackModel ?? groundingFallback404Model;
  if (!discovery && upstream && !upstream.ok && initialGrounding.enableGoogleMaps && noToolsRetryModel) {
    const remainingBeforeRetry = deadlineMs - Date.now();
    if (remainingBeforeRetry >= 500) {
      selectedModel = noToolsRetryModel;
      activeGrounding = { enableGoogleMaps: false };
      let useDisableThinking = !thinkingRejectedModels.has(noToolsRetryModel);
      try {
        upstream = await sendGeminiRequest(
          noToolsRetryModel,
          activeGrounding,
          Math.max(500, remainingBeforeRetry),
          useDisableThinking,
        );
      } catch (error) {
        const errorName = error instanceof Error && SAFE_ERROR_TOKEN_PATTERN.test(error.name)
          ? error.name
          : "unknown";
        console.warn("[assistant] gemini_transport_error", {
          model: noToolsRetryModel,
          grounding: false,
          errorName,
        });
        await options.onTelemetry?.({
          model: noToolsRetryModel,
          outcome: "transport_failure",
          latencyMs: Date.now() - startedAt,
        });
        return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
      }
      if (!upstream.ok && upstream.status === 400 && useDisableThinking) {
        const firstRetryErr = await readSafeGeminiErrorInfo(upstream);
        console.warn("[assistant] gemini_upstream_error", {
          model: noToolsRetryModel,
          status: upstream.status,
          grounding: false,
          errorCode: firstRetryErr.errorCode,
        });
        const remainingBeforeNoThinking = deadlineMs - Date.now();
        if (remainingBeforeNoThinking >= 500) {
          useDisableThinking = false;
          try {
            upstream = await sendGeminiRequest(
              noToolsRetryModel,
              activeGrounding,
              Math.max(500, remainingBeforeNoThinking),
              false,
            );
          } catch (error) {
            const errorName = error instanceof Error && SAFE_ERROR_TOKEN_PATTERN.test(error.name)
              ? error.name
              : "unknown";
            console.warn("[assistant] gemini_transport_error", {
              model: noToolsRetryModel,
              grounding: false,
              errorName,
            });
            await options.onTelemetry?.({
              model: noToolsRetryModel,
              outcome: "transport_failure",
              latencyMs: Date.now() - startedAt,
            });
            return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
          }
        }
      }
      if (!upstream.ok) {
        if (upstream.status >= 300 && upstream.status < 400) {
          await upstream.body?.cancel().catch(() => {});
          console.warn("[assistant] gemini_upstream_error", {
            model: noToolsRetryModel,
            status: upstream.status,
            grounding: false,
            errorCode: "REDIRECT",
          });
        } else if (!upstream.bodyUsed) {
          const retryErrorInfo = await readSafeGeminiErrorInfo(upstream);
          console.warn("[assistant] gemini_upstream_error", {
            model: noToolsRetryModel,
            status: upstream.status,
            grounding: false,
            errorCode: retryErrorInfo.errorCode,
          });
        }
      }
    }
  }

  if (!upstream || !upstream.ok) {
    await options.onTelemetry?.({
      model: selectedModel,
      outcome: "upstream_failure",
      ...(upstream ? { upstreamStatus: upstream.status } : {}),
      latencyMs: Date.now() - startedAt,
    });
    return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
  }

  let parsed: unknown;
  let groundingPlaces: AssistantGroundingPlace[] = [];
  try {
    const rawText = await readBoundedText(upstream, ASSISTANT_GEMINI_RESPONSE_MAX_BYTES);
    ({ parsed, groundingPlaces } = parseGeminiCandidateResponse(
      rawText,
      activeGrounding.enableGoogleMaps,
    ));
  } catch {
    console.warn("[assistant] gemini_invalid_response", {
      model: selectedModel,
      status: upstream.status,
      grounding: activeGrounding.enableGoogleMaps,
      reason: "parse_error",
    });
    await options.onTelemetry?.({
      model: selectedModel,
      outcome: "invalid_response",
      upstreamStatus: upstream.status,
      latencyMs: Date.now() - startedAt,
    });
    return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
  }

  const sanitized = sanitizeAssistantModelOutput(parsed, request, selectedModel, groundingPlaces);
  if (!sanitized || (discovery && !sanitized.groundingPlaces?.length)) {
    console.warn("[assistant] gemini_invalid_response", {
      model: selectedModel,
      status: upstream.status,
      grounding: activeGrounding.enableGoogleMaps,
      reason: "sanitize_empty",
    });
    await options.onTelemetry?.({
      model: selectedModel,
      outcome: "invalid_response",
      upstreamStatus: upstream.status,
      latencyMs: Date.now() - startedAt,
    });
    return { statusCode: 200, body: buildFallbackAssistantResponse(request) };
  }

  await options.onTelemetry?.({
    model: selectedModel,
    outcome: "success",
    upstreamStatus: upstream.status,
    latencyMs: Date.now() - startedAt,
  });
  return { statusCode: 200, body: sanitized };
}
