import { isIP } from "node:net";
import type {
  SemanticField,
  SemanticMapPlace,
  SemanticOpeningPeriod,
  SemanticPlaceDetails,
  SemanticPlacePriceRange,
} from "./socialSemanticExtraction.js";

export type ShareDeliveryProvider = "ubereats" | "foodpanda";

export type ShareDeliveryLink = {
  provider: ShareDeliveryProvider;
  url: string;
};

export type ShareBookingProvider =
  | "inline"
  | "opentable"
  | "tablecheck"
  | "tabelog"
  | "resy"
  | "sevenrooms"
  | "eztable";

export type SharePriceSource = "places" | "screenshot" | "caption";

export type ShareQuickFacts = {
  priceSummary?: string;
  priceSource?: SharePriceSource;
  openNow?: boolean;
  hoursSummary?: string;
  weekdayHours?: string[];
  openingPeriods?: SemanticOpeningPeriod[];
  reservable?: boolean;
  websiteUrl?: string;
  bookingUrl?: string;
  bookingProvider?: ShareBookingProvider;
  phoneNumber?: string;
  mapsUrl?: string;
  deliveryLinks?: ShareDeliveryLink[];
  alreadySaved?: boolean;
  needsBranchConfirmation?: boolean;
};

export type ShareSuggestedAction =
  | "save_review"
  | "save_source"
  | "open_booking"
  | "call_place"
  | "open_delivery";

const maxUrlLength = 512;

const excludedSocialHosts = [
  "instagram.com",
  "facebook.com",
  "fb.com",
  "threads.net",
  "threads.com",
  "tiktok.com",
  "x.com",
  "twitter.com",
];

const exactBookingHosts: Array<{ domain: string; provider: ShareBookingProvider }> = [
  { domain: "inline.app", provider: "inline" },
  { domain: "tablecheck.com", provider: "tablecheck" },
  { domain: "tabelog.com", provider: "tabelog" },
  { domain: "resy.com", provider: "resy" },
  { domain: "sevenrooms.com", provider: "sevenrooms" },
  { domain: "eztable.com", provider: "eztable" },
];

const foodCafeBarTypePattern =
  /(^|_)(restaurant|cafe|coffee|bakery|bar|pub|food|meal|dessert|tea|ice_cream|ramen|sushi|noodle|steak|pizza|burger|hamburger|sandwich|bistro|diner|izakaya|eatery|brunch|breakfast|juice|bubble_tea|pastry|donut|bagel|bbq|barbecue|grill|kitchen|deli|hot_pot|seafood|wine_bar|cocktail_bar)(_|$)/i;

const taiwanAddressPattern = /(台灣|臺灣|台北|臺北|新北|桃園|台中|臺中|台南|臺南|高雄|基隆|新竹|嘉義|屏東|宜蘭|花蓮|台東|臺東|苗栗|彰化|南投|雲林|澎湖|金門|連江|taiwan|taipei)/i;
const foodpandaAsiaAddressPattern = /(台灣|臺灣|taiwan|香港|hong kong|singapore|新加坡|thailand|bangkok|曼谷|泰國|malaysia|馬來西亞|kuala lumpur|philippines|manila|菲律賓)/i;

function hostMatchesDomain(hostname: string, domain: string): boolean {
  return hostname === domain || hostname.endsWith(`.${domain}`);
}

export function sanitizeHttpsUrl(raw: string | undefined): string | undefined {
  if (typeof raw !== "string") return undefined;
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > maxUrlLength || /[\u0000-\u001f\u007f]/.test(trimmed)) return undefined;
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return undefined;
  }
  const hostname = parsed.hostname.toLowerCase();
  if (
    parsed.protocol !== "https:"
    || !hostname
    || parsed.username
    || parsed.password
    || hostname === "localhost"
    || hostname.endsWith(".local")
    || hostname.endsWith(".internal")
    || isIP(hostname.replace(/^\[|\]$/g, "")) !== 0
    || !hostname.includes(".")
  ) {
    return undefined;
  }
  return parsed.href;
}

export function detectBookingProvider(hostname: string): ShareBookingProvider | undefined {
  const lower = hostname.toLowerCase();
  for (const entry of exactBookingHosts) {
    if (hostMatchesDomain(lower, entry.domain)) return entry.provider;
  }
  if (/^(?:[a-z0-9-]+\.)*opentable\.[a-z]{2,3}(?:\.[a-z]{2})?$/.test(lower)) {
    return "opentable";
  }
  return undefined;
}

export function classifyVenueUrl(
  raw: string | undefined,
): { kind: "booking"; url: string; provider: ShareBookingProvider } | { kind: "website"; url: string } | undefined {
  const safeUrl = sanitizeHttpsUrl(raw);
  if (!safeUrl) return undefined;
  const hostname = new URL(safeUrl).hostname.toLowerCase();
  const bookingProvider = detectBookingProvider(hostname);
  if (bookingProvider) {
    return { kind: "booking", url: safeUrl, provider: bookingProvider };
  }
  if (excludedSocialHosts.some(domain => hostMatchesDomain(hostname, domain))) {
    return undefined;
  }
  return { kind: "website", url: safeUrl };
}

export function extractBookingUrlFromText(
  text: string | undefined,
): { url: string; provider: ShareBookingProvider } | undefined {
  if (typeof text !== "string" || !text.includes("https://")) return undefined;
  const matches = text.match(/https:\/\/[^\s<>()[\]"'，。；！？、]+/gi) ?? [];
  for (const raw of matches.slice(0, 10)) {
    const cleaned = raw.replace(/[.,;:!?)]+$/, "");
    const classified = classifyVenueUrl(cleaned);
    if (classified?.kind === "booking") {
      return { url: classified.url, provider: classified.provider };
    }
  }
  return undefined;
}

export function sanitizeMapsUrl(raw: string | undefined, fallbackPlaceId?: string): string | undefined {
  const safe = sanitizeHttpsUrl(raw);
  if (safe) {
    const host = new URL(safe).hostname.toLowerCase();
    if (
      hostMatchesDomain(host, "google.com")
      || hostMatchesDomain(host, "maps.app.goo.gl")
      || host === "goo.gl"
    ) {
      return safe;
    }
  }
  if (typeof fallbackPlaceId === "string" && fallbackPlaceId.trim() && !/[\u0000-\u001f\u007f]/.test(fallbackPlaceId)) {
    return `https://www.google.com/maps/place/?q=place_id:${encodeURIComponent(fallbackPlaceId.trim())}`;
  }
  return undefined;
}

export function sanitizePhoneNumber(raw: string | undefined): string | undefined {
  if (typeof raw !== "string") return undefined;
  const cleaned = raw.trim().replace(/\s+/g, " ");
  if (!cleaned || cleaned.length > 32 || !/^[+\d\s().-]+$/.test(cleaned)) return undefined;
  const digits = cleaned.replace(/\D/g, "");
  if (digits.length < 6 || digits.length > 18) return undefined;
  return cleaned;
}

export function formatPlacesPriceRange(priceRange: SemanticPlacePriceRange | undefined): string | undefined {
  if (!priceRange) return undefined;
  const startUnits = priceRange.startPrice?.units?.trim();
  const endUnits = priceRange.endPrice?.units?.trim();
  const currency = (priceRange.startPrice?.currencyCode ?? priceRange.endPrice?.currencyCode ?? "").trim().toUpperCase();
  const validCurrency = /^[A-Z]{3}$/.test(currency) ? currency : "";
  const validStart = startUnits && /^\d{1,7}$/.test(startUnits) ? startUnits : undefined;
  const validEnd = endUnits && /^\d{1,7}$/.test(endUnits) ? endUnits : undefined;
  if (!validCurrency) return undefined;
  if (validStart && validEnd) return `${validCurrency} ${validStart}–${validEnd}`;
  if (validStart) return `${validCurrency} ${validStart}+`;
  if (validEnd) return `≤ ${validCurrency} ${validEnd}`;
  return undefined;
}

export function formatPlacesPriceLevel(priceLevel: string | undefined): string | undefined {
  switch (priceLevel) {
    case "PRICE_LEVEL_FREE":
      return "Free";
    case "PRICE_LEVEL_INEXPENSIVE":
      return "$";
    case "PRICE_LEVEL_MODERATE":
      return "$$";
    case "PRICE_LEVEL_EXPENSIVE":
      return "$$$";
    case "PRICE_LEVEL_VERY_EXPENSIVE":
      return "$$$$";
    default:
      return undefined;
  }
}

export type TextPriceHint = {
  priceSummary: string;
  priceSource: "screenshot" | "caption";
  minSpend?: string;
};

function cleanPriceSnippet(value: string): string {
  return value.replace(/\s+/g, " ").trim().slice(0, 48);
}

function extractMinSpendFromText(text: string): string | undefined {
  const match = text.match(/(?:每人)?低消[：:\s]*([^\n\r,，。；;！!|｜/／()（）\s]{1,16}(?:\s*(?:元|円|杯|份|道|飲品|飲料))?)/u);
  if (!match?.[1]) return undefined;
  const detail = match[1].trim();
  if (!detail) return undefined;
  return cleanPriceSnippet(`低消 ${detail}`);
}

function extractCurrencyPriceFromText(text: string): string | undefined {
  const prefixMatch = text.match(
    /(?:^|[^\p{L}\p{N}])((?:NT\$|NTD\s*|TWD\s*|US\$|USD\s*|HK\$|HKD\s*|JPY\s*|[¥￥$＄€£])\s*\d{1,6}(?:,\d{3})*(?:\s*[~～\-–—]\s*(?:NT\$|NTD\s*|TWD\s*|US\$|USD\s*|HK\$|HKD\s*|JPY\s*|[¥￥$＄€£])?\s*\d{1,6}(?:,\d{3})*)?\+?)/iu,
  );
  if (prefixMatch?.[1]) {
    return cleanPriceSnippet(prefixMatch[1].replace(/＄/g, "$").replace(/￥/g, "¥"));
  }
  const suffixMatch = text.match(
    /(?:^|[^\p{L}\p{N}])((?:約|均消|人均)?\s*\d{2,6}(?:,\d{3})*(?:\s*[~～\-–—]\s*\d{2,6}(?:,\d{3})*)?\s*(?:元|円|台幣|新台幣|日幣|日圓))/u,
  );
  if (suffixMatch?.[1]) {
    return cleanPriceSnippet(suffixMatch[1]);
  }
  return undefined;
}

function extractPriceFromSingleSource(
  text: string | undefined,
  groundedPrices: SemanticField[],
  source: "screenshot" | "caption",
): TextPriceHint | undefined {
  const minSpend = typeof text === "string" && text.trim() ? extractMinSpendFromText(text) : undefined;
  const grounded = groundedPrices.find(item => item.value.trim().length > 0)?.value;
  const regexPrice = typeof text === "string" && text.trim() ? extractCurrencyPriceFromText(text) : undefined;
  const primaryPrice = grounded ? cleanPriceSnippet(grounded) : regexPrice;

  if (primaryPrice && minSpend && !primaryPrice.includes("低消")) {
    return {
      priceSummary: `${primaryPrice} · ${minSpend}`.slice(0, 64),
      priceSource: source,
      minSpend,
    };
  }
  if (primaryPrice) {
    return { priceSummary: primaryPrice, priceSource: source, ...(minSpend ? { minSpend } : {}) };
  }
  if (minSpend) {
    return { priceSummary: minSpend, priceSource: source, minSpend };
  }
  return undefined;
}

export function extractTextPriceHint(sources: {
  caption?: string;
  ocrText?: string;
  priceMentions?: SemanticField[];
}): TextPriceHint | undefined {
  const ocrMentions = (sources.priceMentions ?? []).filter(item => item.source === "ocr");
  const captionMentions = (sources.priceMentions ?? []).filter(item => item.source === "caption");

  const fromOcr = extractPriceFromSingleSource(sources.ocrText, ocrMentions, "screenshot");
  if (fromOcr) return fromOcr;
  return extractPriceFromSingleSource(sources.caption, captionMentions, "caption");
}

function approximateTimezoneOffsetHours(coords?: { latitude: number; longitude: number }): number {
  if (!coords || !Number.isFinite(coords.latitude) || !Number.isFinite(coords.longitude)) return 0;
  const { latitude, longitude } = coords;
  if (latitude >= 21.5 && latitude <= 26.5 && longitude >= 119 && longitude <= 123) return 8;
  if (latitude >= 24 && latitude <= 46 && longitude > 123 && longitude <= 146) return 9;
  return Math.max(-12, Math.min(14, Math.round(longitude / 15)));
}

export function formatHoursSummary(
  weekdayDescriptions: string[] | undefined,
  coords?: { latitude: number; longitude: number },
  now: Date = new Date(),
): string | undefined {
  if (!Array.isArray(weekdayDescriptions) || weekdayDescriptions.length === 0) return undefined;
  const cleanEntries = weekdayDescriptions
    .filter((entry): entry is string => typeof entry === "string" && entry.trim().length > 0)
    .map(entry => entry.trim().replace(/\s+/g, " "));
  if (cleanEntries.length === 0) return undefined;
  if (cleanEntries.length === 7) {
    const offsetHours = approximateTimezoneOffsetHours(coords);
    const localDay = new Date(now.getTime() + offsetHours * 3_600_000).getUTCDay();
    const mondayFirstIndex = (localDay + 6) % 7;
    const today = cleanEntries[mondayFirstIndex];
    if (today) return today.slice(0, 120);
  }
  return cleanEntries[0]?.slice(0, 120);
}

export function isFoodCafeBarVenue(types: string[] | undefined): boolean {
  if (!Array.isArray(types) || types.length === 0) return false;
  return types.some(type => foodCafeBarTypePattern.test(type));
}

function isTaiwanLocation(place: SemanticMapPlace): boolean {
  if (taiwanAddressPattern.test(place.address)) return true;
  return place.latitude >= 21.5 && place.latitude <= 26.5 && place.longitude >= 119 && place.longitude <= 123;
}

function isFoodpandaAsiaMarket(place: SemanticMapPlace): boolean {
  if (isTaiwanLocation(place) || foodpandaAsiaAddressPattern.test(place.address)) return true;
  const { latitude, longitude } = place;
  // HK, Singapore, Thailand, Malaysia, Philippines bounding boxes
  if (latitude >= 22.1 && latitude <= 22.6 && longitude >= 113.8 && longitude <= 114.5) return true;
  if (latitude >= 1.1 && latitude <= 1.5 && longitude >= 103.6 && longitude <= 104.1) return true;
  return false;
}

export function buildDeliveryLinks(
  venueName: string,
  place?: SemanticMapPlace,
): ShareDeliveryLink[] | undefined {
  if (!place || !isFoodCafeBarVenue(place.types)) return undefined;
  if (place.details?.delivery === false) return undefined;
  const query = (place.name || venueName).trim();
  if (!query) return undefined;
  const encoded = encodeURIComponent(query);
  const links: ShareDeliveryLink[] = [
    {
      provider: "ubereats",
      url: `https://www.ubereats.com/search?q=${encoded}`,
    },
  ];
  if (isFoodpandaAsiaMarket(place)) {
    const host = isTaiwanLocation(place) ? "www.foodpanda.com.tw" : "www.foodpanda.com";
    links.push({
      provider: "foodpanda",
      url: `https://${host}/search?q=${encoded}`,
    });
  }
  return links;
}

export function buildCandidateQuickFacts(input: {
  venueName: string;
  matchedPlace?: SemanticMapPlace;
  verifiedPlaceId?: string;
  needsBranchConfirmation?: boolean;
  textPrice?: TextPriceHint;
  captionBookingUrl?: { url: string; provider: ShareBookingProvider };
  now?: Date;
}): ShareQuickFacts | undefined {
  const details: SemanticPlaceDetails | undefined = input.matchedPlace?.details;
  const facts: ShareQuickFacts = {};

  const placesRange = formatPlacesPriceRange(details?.priceRange);
  const placesLevel = formatPlacesPriceLevel(details?.priceLevel);
  if (placesRange) {
    facts.priceSummary = input.textPrice?.minSpend && !placesRange.includes(input.textPrice.minSpend)
      ? `${placesRange} · ${input.textPrice.minSpend}`.slice(0, 72)
      : placesRange;
    facts.priceSource = "places";
  } else if (input.textPrice) {
    facts.priceSummary = input.textPrice.priceSummary;
    facts.priceSource = input.textPrice.priceSource;
  } else if (placesLevel) {
    facts.priceSummary = placesLevel;
    facts.priceSource = "places";
  }

  if (typeof details?.openNow === "boolean") {
    facts.openNow = details.openNow;
  }

  const hoursSummary = formatHoursSummary(
    details?.weekdayDescriptions,
    input.matchedPlace
      ? { latitude: input.matchedPlace.latitude, longitude: input.matchedPlace.longitude }
      : undefined,
    input.now,
  );
  if (hoursSummary) {
    facts.hoursSummary = hoursSummary;
  }
  if (Array.isArray(details?.weekdayDescriptions) && details.weekdayDescriptions.length > 0) {
    const cleanWeekdays = details.weekdayDescriptions
      .map(entry => entry.trim().replace(/\s+/g, " "))
      .filter(Boolean)
      .slice(0, 7);
    if (cleanWeekdays.length > 0) {
      facts.weekdayHours = cleanWeekdays;
    }
  }
  if (Array.isArray(details?.openingPeriods) && details.openingPeriods.length > 0) {
    facts.openingPeriods = details.openingPeriods;
  }

  if (typeof details?.reservable === "boolean") {
    facts.reservable = details.reservable;
  }

  const classifiedWebsite = classifyVenueUrl(details?.websiteUri);
  if (classifiedWebsite?.kind === "booking") {
    facts.bookingUrl = classifiedWebsite.url;
    facts.bookingProvider = classifiedWebsite.provider;
  } else if (classifiedWebsite?.kind === "website") {
    facts.websiteUrl = classifiedWebsite.url;
  }

  if (!facts.bookingUrl && input.captionBookingUrl) {
    facts.bookingUrl = input.captionBookingUrl.url;
    facts.bookingProvider = input.captionBookingUrl.provider;
  }

  const phoneNumber = sanitizePhoneNumber(details?.nationalPhoneNumber ?? details?.internationalPhoneNumber);
  if (phoneNumber) {
    facts.phoneNumber = phoneNumber;
  }

  const mapsUrl = sanitizeMapsUrl(details?.googleMapsUri, input.verifiedPlaceId);
  if (mapsUrl) {
    facts.mapsUrl = mapsUrl;
  }

  const deliveryLinks = buildDeliveryLinks(input.venueName, input.matchedPlace);
  if (deliveryLinks && deliveryLinks.length > 0) {
    facts.deliveryLinks = deliveryLinks;
  }

  if (input.needsBranchConfirmation === true && Object.keys(facts).length > 0) {
    facts.needsBranchConfirmation = true;
  }

  return Object.keys(facts).length > 0 ? facts : undefined;
}

export function buildSuggestedActions(input: {
  hasCandidates: boolean;
  quickFacts?: ShareQuickFacts;
}): ShareSuggestedAction[] {
  if (!input.hasCandidates) return ["save_source"];
  const actions: ShareSuggestedAction[] = ["save_review"];
  const quickFacts = input.quickFacts;
  if (!quickFacts) return actions;

  const secondary: ShareSuggestedAction[] = [];
  if (
    Boolean(quickFacts.bookingUrl)
    || (quickFacts.reservable === true && Boolean(quickFacts.websiteUrl || quickFacts.mapsUrl))
  ) {
    secondary.push("open_booking");
  }
  if (Boolean(quickFacts.phoneNumber)) {
    secondary.push("call_place");
  }
  if (Array.isArray(quickFacts.deliveryLinks) && quickFacts.deliveryLinks.length > 0) {
    secondary.push("open_delivery");
  }

  for (const action of secondary.slice(0, 2)) {
    actions.push(action);
  }
  return actions;
}
