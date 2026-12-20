import {
  RelatedPlaceSourcesOwnerRateLimiter,
  type RelatedPlaceSourcesQuotaResult,
} from "./relatedPlaceSourcesEndpoint.js";

export type GoogleMapsImportedPlace = {
  name: string;
  address: string;
  latitude: number;
  longitude: number;
  placeKey: string;
};

export type GoogleMapsListImportResponse = {
  title: string;
  totalCount: number;
  places: GoogleMapsImportedPlace[];
};

export type GoogleMapsListImportResult =
  | { statusCode: 200; body: GoogleMapsListImportResponse }
  | { statusCode: 400; body: { error: string } }
  | { statusCode: 422; body: { error: string } }
  | { statusCode: 429; retryAfterSeconds: number; body: { error: string; retryAfterSeconds: number } };

export type GoogleMapsListImportOptions = {
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  consumeQuota?: () => RelatedPlaceSourcesQuotaResult;
};

export const GOOGLE_MAPS_LIST_IMPORT_MAX_BODY_BYTES = 8 * 1024;
export const GOOGLE_MAPS_LIST_MAX_URL_CHARS = 2_048;
export const GOOGLE_MAPS_LIST_MAX_REDIRECTS = 5;
export const GOOGLE_MAPS_LIST_MAX_RESPONSE_BYTES = 4_000_000;
export const GOOGLE_MAPS_LIST_MAX_ENTRIES = 500;
export const GOOGLE_MAPS_LIST_TIMEOUT_MS = 15_000;

const SHORT_LINK_HOSTS = new Set([
  "maps.app.goo.gl",
  "goo.gl",
  "g.co",
  "search.app",
]);

// Official Google Maps regional ccTLD allowlist (strictly anchored, explicit ccTLDs only — no wildcard [a-z]{2}).
const GOOGLE_MAPS_REGIONAL_HOST_RE = /^(?:(?:www|maps)\.)?google\.(?:com|co\.(?:jp|uk|kr|in|id|th|nz|za|il)|com\.(?:tw|hk|sg|au|my|ph|vn|br|mx|ar|tr|ua)|ca|de|fr|it|es|nl|be|ch|at|se|no|dk|fi|pl|pt|ie|cz|gr|hu|ro|sk|bg|hr|si|lt|lv|ee|is|lu|cl|pe|cn)$/;

function isTrustedListPageHost(host: string): boolean {
  return GOOGLE_MAPS_REGIONAL_HOST_RE.test(host);
}

function isTrustedGoogleMapsHost(host: string): boolean {
  return SHORT_LINK_HOSTS.has(host) || isTrustedListPageHost(host);
}

const PLACELIST_PATH_RE = /^\/maps\/placelists\/list\/([A-Za-z0-9_-]{10,256})\/?$/;
const DATA_LIST_PATH_RE = /^\/maps\/@\/data=.*!11m1!2s([A-Za-z0-9_-]{10,256})(?:!|$)/;
const COLLECTION_LIST_PATH_RE = /^\/(?:collections\/s\/list|interests\/saved\/list)\/([A-Za-z0-9_-]{8,256})(?:\/[A-Za-z0-9_-]{8,256})?\/?$/;
const SAFE_LIST_ID_RE = /^[A-Za-z0-9_-]{10,256}$/;

export type GoogleListSourceKind = "maps_placelist" | "google_collection";

export class GoogleMapsListInputError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "GoogleMapsListInputError";
  }
}

export class GoogleMapsListUnreadableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "GoogleMapsListUnreadableError";
  }
}

export function createGoogleMapsListImportRateLimiter(
  limit = 15,
  windowMs = 60 * 1_000,
  now: () => number = Date.now,
): RelatedPlaceSourcesOwnerRateLimiter {
  return new RelatedPlaceSourcesOwnerRateLimiter(limit, windowMs, 10_000, now);
}

function normalizedHost(url: URL): string {
  return url.hostname.toLowerCase().replace(/\.+$/, "");
}

export function parseTrustedGoogleMapsUrl(rawUrl: string): URL {
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.length > GOOGLE_MAPS_LIST_MAX_URL_CHARS) {
    throw new GoogleMapsListInputError("A valid Google Maps list URL is required");
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new GoogleMapsListInputError("Invalid URL format");
  }
  if (parsed.protocol !== "https:") {
    throw new GoogleMapsListInputError("Only https:// Google Maps URLs are allowed");
  }
  if (parsed.username || parsed.password || parsed.port) {
    throw new GoogleMapsListInputError("URL must not include credentials or a custom port");
  }
  const host = normalizedHost(parsed);
  if (!isTrustedGoogleMapsHost(host)) {
    throw new GoogleMapsListInputError("Only trusted Google Maps hosts are allowed");
  }
  return parsed;
}

export function extractGoogleMapsListId(url: URL): string | null {
  const host = normalizedHost(url);
  if (!isTrustedListPageHost(host)) return null;
  const path = url.pathname;
  const direct = path.match(PLACELIST_PATH_RE);
  if (direct?.[1]) return direct[1];
  const dataMatch = path.match(DATA_LIST_PATH_RE);
  if (dataMatch?.[1]) return dataMatch[1];
  return null;
}

export function extractGoogleCollectionListId(url: URL): string | null {
  const host = normalizedHost(url);
  if (!isTrustedListPageHost(host)) return null;
  const match = url.pathname.match(COLLECTION_LIST_PATH_RE);
  return match?.[1] ?? null;
}

function extractListTarget(url: URL): { listId: string; sourceKind: GoogleListSourceKind } | null {
  const mapsListId = extractGoogleMapsListId(url);
  if (mapsListId) {
    return { listId: mapsListId, sourceKind: "maps_placelist" };
  }
  const collectionListId = extractGoogleCollectionListId(url);
  if (collectionListId) {
    return { listId: collectionListId, sourceKind: "google_collection" };
  }
  return null;
}

export function buildEntityListUrl(listId: string): URL {
  if (!SAFE_LIST_ID_RE.test(listId)) {
    throw new GoogleMapsListUnreadableError("Invalid Google Maps list identifier");
  }
  const url = new URL("https://www.google.com/maps/preview/entitylist/getlist");
  url.searchParams.set("hl", "zh-TW");
  url.searchParams.set("pb", `!1m1!1s${listId}!2e2!3e2!4i${GOOGLE_MAPS_LIST_MAX_ENTRIES}`);
  return url;
}

function resolveTrustedRedirectUrl(
  location: string,
  current: URL,
  privateListMessage: string,
): URL {
  let nextUrl: URL;
  try {
    nextUrl = new URL(location, current);
  } catch {
    throw new GoogleMapsListUnreadableError("Redirect target from Google was invalid");
  }
  const nextHost = normalizedHost(nextUrl);
  if (nextHost === "accounts.google.com" || nextHost === "consent.google.com") {
    throw new GoogleMapsListUnreadableError(privateListMessage);
  }
  // Strictly validate every redirect hop against the trusted Google host allowlist (SSRF guard).
  return parseTrustedGoogleMapsUrl(nextUrl.toString());
}

export async function expandGoogleMapsListUrl(
  rawUrl: string,
  options: { fetchImpl?: typeof fetch; timeoutMs?: number } = {},
): Promise<{ resolvedUrl: URL; listId: string; sourceKind: GoogleListSourceKind }> {
  let current = parseTrustedGoogleMapsUrl(rawUrl);
  const direct = extractListTarget(current);
  if (direct) {
    return { resolvedUrl: current, ...direct };
  }

  const fetchImpl = options.fetchImpl ?? fetch;
  const timeoutMs = options.timeoutMs ?? GOOGLE_MAPS_LIST_TIMEOUT_MS;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(new DOMException("Timeout", "TimeoutError")), timeoutMs);

  try {
    for (let hop = 0; hop < GOOGLE_MAPS_LIST_MAX_REDIRECTS; hop += 1) {
      const response = await fetchImpl(current.toString(), {
        method: "GET",
        redirect: "manual",
        headers: {
          "User-Agent": "Mozilla/5.0",
          Accept: "text/html,application/xhtml+xml",
        },
        signal: controller.signal,
      });

      // Drain/cancel body promptly on redirect responses.
      if (response.status >= 300 && response.status < 400) {
        await response.body?.cancel().catch(() => {});
        const location = response.headers.get("location");
        if (!location) {
          throw new GoogleMapsListUnreadableError(
            "Could not expand this Google list link. Please copy the full shared list link and try again.",
          );
        }
        current = resolveTrustedRedirectUrl(
          location,
          current,
          "This Google list requires sign-in. Set link sharing to Public and try again.",
        );
        const found = extractListTarget(current);
        if (found) {
          return { resolvedUrl: current, ...found };
        }
        continue;
      }

      await response.body?.cancel().catch(() => {});
      break;
    }
  } catch (error) {
    if (error instanceof GoogleMapsListInputError || error instanceof GoogleMapsListUnreadableError) {
      throw error;
    }
    throw new GoogleMapsListUnreadableError(
      "Could not reach Google to expand this list link. Please try again.",
    );
  } finally {
    clearTimeout(timer);
  }

  throw new GoogleMapsListUnreadableError(
    "This link does not point to a public Google Maps or Google Saved shared list. Set link sharing to Public and try again.",
  );
}

async function readBoundedBytes(
  response: Response,
  maxBytes: number,
  signal: AbortSignal,
): Promise<Buffer> {
  const declaredLen = Number(response.headers.get("content-length") ?? "0");
  if (Number.isFinite(declaredLen) && declaredLen > maxBytes) {
    throw new GoogleMapsListUnreadableError("Google Maps list response exceeded size limit");
  }
  const reader = response.body?.getReader();
  if (!reader) {
    const buf = Buffer.from(await response.arrayBuffer());
    if (buf.byteLength > maxBytes) {
      throw new GoogleMapsListUnreadableError("Google Maps list response exceeded size limit");
    }
    return buf;
  }
  const cancel = () => {
    void reader.cancel().catch(() => {});
  };
  signal.addEventListener("abort", cancel, { once: true });
  try {
    const chunks: Uint8Array[] = [];
    let total = 0;
    while (true) {
      const { done, value } = await reader.read();
      signal.throwIfAborted();
      if (done) break;
      if (value.byteLength > maxBytes - total) {
        await reader.cancel().catch(() => {});
        throw new GoogleMapsListUnreadableError("Google Maps list response exceeded size limit");
      }
      chunks.push(value);
      total += value.byteLength;
    }
    return Buffer.concat(chunks, total);
  } finally {
    signal.removeEventListener("abort", cancel);
    reader.releaseLock();
  }
}

export function parseGoogleMapsEntityListPayload(
  rawBytes: Uint8Array,
  expectedListId: string,
): GoogleMapsListImportResponse {
  const unreadableMsg =
    "Could not read this Google Maps list. Make sure link sharing is set to Public, then try again.";
  if (rawBytes.byteLength === 0 || rawBytes.byteLength > GOOGLE_MAPS_LIST_MAX_RESPONSE_BYTES) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  let text = Buffer.from(rawBytes).toString("utf8");
  if (text.startsWith(")]}'\r\n")) {
    text = text.slice(6);
  } else if (text.startsWith(")]}'\n")) {
    text = text.slice(5);
  }

  let outer: unknown;
  try {
    outer = JSON.parse(text);
  } catch {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  if (!Array.isArray(outer) || outer.length === 0 || !Array.isArray(outer[0])) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }
  const list = outer[0] as unknown[];
  if (list.length <= 12) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  const identity = list[0];
  if (!Array.isArray(identity) || identity[0] !== expectedListId) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  const rawTitle = list[4];
  if (typeof rawTitle !== "string" || !rawTitle.trim()) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }
  const title = Array.from(rawTitle.trim()).slice(0, 200).join("");

  const rawTotal = list[12];
  if (
    typeof rawTotal !== "number" ||
    !Number.isFinite(rawTotal) ||
    !Number.isInteger(rawTotal) ||
    rawTotal < 0 ||
    rawTotal > 1_000_000
  ) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  const rows = Array.isArray(list[8]) ? (list[8] as unknown[]) : [];
  const places: GoogleMapsImportedPlace[] = [];
  const seen = new Set<string>();

  for (const row of rows) {
    if (places.length >= GOOGLE_MAPS_LIST_MAX_ENTRIES) break;
    if (!Array.isArray(row) || row.length <= 2) continue;
    const place = row[1];
    const rawName = row[2];
    if (!Array.isArray(place) || place.length <= 6) continue;
    if (typeof rawName !== "string") continue;
    const name = rawName.trim();
    if (!name || name.length > 512) continue;

    const rawAddress = place[4];
    if (typeof rawAddress !== "string" || rawAddress.length > 2_000) continue;
    const address = rawAddress.trim();

    const coord = place[5];
    if (!Array.isArray(coord) || coord.length <= 3) continue;
    const lat = coord[2];
    const lng = coord[3];
    if (
      typeof lat !== "number" ||
      typeof lng !== "number" ||
      !Number.isFinite(lat) ||
      !Number.isFinite(lng) ||
      lat < -90 ||
      lat > 90 ||
      lng < -180 ||
      lng > 180 ||
      (lat === 0 && lng === 0)
    ) {
      continue;
    }

    const ids = Array.isArray(place[6]) ? (place[6] as unknown[]) : [];
    const placeKey =
      ids.length === 2 &&
      typeof ids[0] === "string" &&
      typeof ids[1] === "string" &&
      ids[0].length > 0 &&
      ids[1].length > 0
        ? `${ids[0]}:${ids[1]}`
        : `${name}|${address}|${lat}|${lng}`;

    if (seen.has(placeKey)) continue;
    seen.add(placeKey);

    places.push({
      name,
      address,
      latitude: lat,
      longitude: lng,
      placeKey,
    });
  }

  if (places.length === 0) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  return {
    title,
    totalCount: rawTotal,
    places,
  };
}

const HTML_ENTITY_RE = /&(?:amp|quot|#34|#39|apos|lt|gt|#x([0-9a-f]+)|#(\d+));/gi;
const ESCAPED_URL_TOKEN_RE = /\\{1,2}(?:u([0-9a-f]{4})|x([0-9a-f]{2})|\/)/gi;
const CONTROL_AND_ZERO_WIDTH_RE = /[\u0000-\u001F\u007F\u200B-\u200D\uFEFF]+/g;
// Anchored on literal `maps` so V8 SIMD-skips noise; slice starts at `maps` and prepends `/` during match.
const RAW_MAPS_PLACE_MARKER_RE = /maps(?:\\{1,2}(?:u002f|x2f)|\\{1,2}\/|\/)place(?:\\{1,2}(?:u002f|x2f)|\\{1,2}\/|\/)/gi;
// Slice is already bounded by the enclosing attribute/string delimiter before unescaping,
// so apostrophes (literal in "..." or decoded from &#39;) remain intact inside place slugs like "Joe's+Cafe".
const NORMALIZED_PLACE_PATH_RE = /^maps\/place\/([^"<>\s\\?#/]+)(?:\/[^"<>\s\\]*)?/i;

function decodeHtmlEntities(value: string): string {
  if (!value.includes("&")) return value;
  return value.replace(HTML_ENTITY_RE, (full, hex?: string, dec?: string) => {
    if (hex) {
      const cp = Number.parseInt(hex, 16);
      return Number.isFinite(cp) && cp > 0 && cp <= 0x10ffff ? String.fromCodePoint(cp) : "";
    }
    if (dec) {
      const cp = Number.parseInt(dec, 10);
      return Number.isFinite(cp) && cp > 0 && cp <= 0x10ffff ? String.fromCodePoint(cp) : "";
    }
    switch (full.toLowerCase()) {
      case "&amp;": return "&";
      case "&quot;":
      case "&#34;": return "\"";
      case "&#39;":
      case "&apos;": return "'";
      case "&lt;": return "<";
      case "&gt;": return ">";
      default: return full;
    }
  });
}

function unescapeUrlSlice(slice: string): string {
  const unescaped = slice.includes("\\")
    ? slice.replace(ESCAPED_URL_TOKEN_RE, (_, uHex?: string, xHex?: string) => {
        if (uHex) return String.fromCharCode(Number.parseInt(uHex, 16));
        if (xHex) return String.fromCharCode(Number.parseInt(xHex, 16));
        return "/";
      })
    : slice;
  return decodeHtmlEntities(unescaped);
}

function clampCodePoints(value: string, maxLen: number): string {
  const cleaned = value.replace(CONTROL_AND_ZERO_WIDTH_RE, "").trim();
  return Array.from(cleaned).slice(0, maxLen).join("");
}

function extractCollectionTitle(html: string): string {
  const headSlice = html.slice(0, 65_536);
  const ogMatch =
    headSlice.match(/<meta\b[^>]*\bproperty=["']og:title["'][^>]*\bcontent=["']([^"']{1,400})["'][^>]*>/i) ??
    headSlice.match(/<meta\b[^>]*\bcontent=["']([^"']{1,400})["'][^>]*\bproperty=["']og:title["'][^>]*>/i);
  const titleMatch = headSlice.match(/<title[^>]*>([^<]{1,400})<\/title>/i);
  const raw = decodeHtmlEntities((ogMatch?.[1] ?? titleMatch?.[1] ?? "").trim())
    .replace(CONTROL_AND_ZERO_WIDTH_RE, "")
    .replace(/\s*[-–|·]\s*(?:Google\s*(?:Collections|Saved|Search|Maps)?|Google)\s*$/i, "")
    .trim();
  if (!raw || /^(?:google|sign in|google accounts|saved|collections)$/i.test(raw)) {
    return "Google Saved collection";
  }
  return clampCodePoints(raw, 200);
}

function extractReliableCoords(urlSegment: string): { lat: number; lng: number } | null {
  // Require exact entity pin coordinates (`!3d<lat>!4d<lng>`); never treat camera viewport `@lat,lng,zoom` as a place pin.
  const match = urlSegment.match(/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/);
  if (!match?.[1] || !match[2]) return null;
  const lat = Number(match[1]);
  const lng = Number(match[2]);
  if (
    !Number.isFinite(lat) ||
    !Number.isFinite(lng) ||
    lat < -90 ||
    lat > 90 ||
    lng < -180 ||
    lng > 180 ||
    (lat === 0 && lng === 0)
  ) {
    return null;
  }
  return { lat, lng };
}

function decodeGooglePlaceSlug(rawSlug: string): string {
  const withoutTrailing = rawSlug.replace(/\/@.*$/, "").replace(/[?&].*$/, "");
  const withSpaces = withoutTrailing.replace(/\+/g, " ");
  let decoded = withSpaces;
  try {
    decoded = decodeURIComponent(withSpaces);
  } catch {
    decoded = withSpaces;
  }
  return decoded.replace(CONTROL_AND_ZERO_WIDTH_RE, "").replace(/\s+/g, " ").trim();
}

export function parseGoogleCollectionHtmlPayload(
  rawBytes: Uint8Array,
): GoogleMapsListImportResponse {
  const unreadableMsg =
    "Could not read this Google Saved collection. Make sure link sharing is set to Public and the collection includes Google Maps places.";
  if (rawBytes.byteLength === 0 || rawBytes.byteLength > GOOGLE_MAPS_LIST_MAX_RESPONSE_BYTES) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  const rawHtml = Buffer.from(rawBytes).toString("utf8");
  const title = extractCollectionTitle(rawHtml);

  const places: GoogleMapsImportedPlace[] = [];
  const seen = new Set<string>();
  RAW_MAPS_PLACE_MARKER_RE.lastIndex = 0;

  let marker: RegExpExecArray | null;
  while ((marker = RAW_MAPS_PLACE_MARKER_RE.exec(rawHtml)) !== null) {
    if (places.length >= GOOGLE_MAPS_LIST_MAX_ENTRIES) break;
    const start = marker.index;
    // Require a real path separator (`/`, `\/`, `\u002f`, or `\x2f`) immediately before `maps`.
    const prev = start > 0 ? rawHtml.slice(Math.max(0, start - 7), start) : "";
    if (!/(?:\/|\\{1,2}(?:u002f|x2f))$/i.test(prev)) continue;
    // Detect enclosing attribute/string quote (`"` or `'`) before this URL so apostrophes inside
    // double-quoted URLs (e.g. "https://.../maps/place/Joe's+Cafe/...") never truncate the URL.
    let enclosingQuote = 0;
    const lookbackStart = Math.max(0, start - 96);
    for (let i = start - 1; i >= lookbackStart; i -= 1) {
      const code = rawHtml.charCodeAt(i);
      if (code === 34 || code === 39) {
        enclosingQuote = code;
        break;
      }
      if (code === 60 || code === 62 || code <= 32) break;
    }

    const endLimit = Math.min(rawHtml.length, start + GOOGLE_MAPS_LIST_MAX_URL_CHARS);
    // Stop at the matching closing quote (or either quote if unquoted) so adjacent entries can never bleed.
    let end = endLimit;
    for (let i = start + marker[0].length; i < endLimit; i += 1) {
      const code = rawHtml.charCodeAt(i);
      const isClosingQuote = enclosingQuote !== 0 ? code === enclosingQuote : (code === 34 || code === 39);
      if (isClosingQuote || code === 60 || code === 62 || code <= 32) {
        end = i;
        break;
      }
    }
    const normalizedSlice = unescapeUrlSlice(rawHtml.slice(start, end));
    const placeMatch = normalizedSlice.match(NORMALIZED_PLACE_PATH_RE);
    if (!placeMatch?.[1]) continue;

    const fullUrl = placeMatch[0];
    const name = decodeGooglePlaceSlug(placeMatch[1]);
    if (!name || name.length > 512) continue;

    // Extract coordinates strictly from this place URL alone to prevent cross-entry contamination.
    const coords = extractReliableCoords(fullUrl);
    if (!coords) continue;

    const ftidMatch = fullUrl.match(/!1s(0x[0-9a-f]+:0x[0-9a-f]+)/i);
    const placeKey = ftidMatch?.[1]
      ? ftidMatch[1].toLowerCase()
      : `${name}|${coords.lat}|${coords.lng}`;

    if (seen.has(placeKey)) continue;
    seen.add(placeKey);

    places.push({
      name: clampCodePoints(name, 512),
      address: "",
      latitude: coords.lat,
      longitude: coords.lng,
      placeKey,
    });
  }

  if (places.length === 0) {
    throw new GoogleMapsListUnreadableError(unreadableMsg);
  }

  return {
    title,
    totalCount: places.length,
    places,
  };
}

async function fetchEntityListPayload(
  listId: string,
  fetchImpl: typeof fetch,
  timeoutMs: number,
): Promise<GoogleMapsListImportResponse> {
  const listUrl = buildEntityListUrl(listId);
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(new DOMException("Timeout", "TimeoutError")), timeoutMs);
  try {
    const response = await fetchImpl(listUrl.toString(), {
      method: "GET",
      redirect: "error",
      headers: {
        "User-Agent": "Mozilla/5.0",
        Accept: "application/json,text/plain,*/*",
      },
      signal: controller.signal,
    });

    if (response.status !== 200) {
      await response.body?.cancel().catch(() => {});
      throw new GoogleMapsListUnreadableError(
        "Could not read this Google Maps list. Make sure link sharing is set to Public, then try again.",
      );
    }

    const rawBytes = await readBoundedBytes(
      response,
      GOOGLE_MAPS_LIST_MAX_RESPONSE_BYTES,
      controller.signal,
    );
    return parseGoogleMapsEntityListPayload(rawBytes, listId);
  } finally {
    clearTimeout(timer);
  }
}

async function fetchPublicCollectionHtml(
  collectionUrl: URL,
  fetchImpl: typeof fetch,
  timeoutMs: number,
): Promise<GoogleMapsListImportResponse> {
  let current = parseTrustedGoogleMapsUrl(collectionUrl.toString());
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(new DOMException("Timeout", "TimeoutError")), timeoutMs);
  try {
    for (let hop = 0; hop <= GOOGLE_MAPS_LIST_MAX_REDIRECTS; hop += 1) {
      const response = await fetchImpl(current.toString(), {
        method: "GET",
        redirect: "manual",
        headers: {
          "User-Agent": "Mozilla/5.0",
          Accept: "text/html,application/xhtml+xml",
        },
        signal: controller.signal,
      });

      if (response.status >= 300 && response.status < 400) {
        await response.body?.cancel().catch(() => {});
        const location = response.headers.get("location");
        if (!location || hop === GOOGLE_MAPS_LIST_MAX_REDIRECTS) {
          throw new GoogleMapsListUnreadableError(
            "Could not read this Google Saved collection. Make sure link sharing is set to Public, then try again.",
          );
        }
        current = resolveTrustedRedirectUrl(
          location,
          current,
          "Could not read this Google Saved collection. Make sure link sharing is set to Public, then try again.",
        );
        const mapsId = extractGoogleMapsListId(current);
        if (mapsId) {
          return await fetchEntityListPayload(mapsId, fetchImpl, timeoutMs);
        }
        continue;
      }

      if (response.status !== 200) {
        await response.body?.cancel().catch(() => {});
        throw new GoogleMapsListUnreadableError(
          "Could not read this Google Saved collection. Make sure link sharing is set to Public, then try again.",
        );
      }

      const rawBytes = await readBoundedBytes(
        response,
        GOOGLE_MAPS_LIST_MAX_RESPONSE_BYTES,
        controller.signal,
      );
      return parseGoogleCollectionHtmlPayload(rawBytes);
    }
  } finally {
    clearTimeout(timer);
  }

  throw new GoogleMapsListUnreadableError(
    "Could not read this Google Saved collection. Make sure link sharing is set to Public, then try again.",
  );
}

export async function executeGoogleMapsListImport(
  rawBody: unknown,
  options: GoogleMapsListImportOptions = {},
): Promise<GoogleMapsListImportResult> {
  if (!rawBody || typeof rawBody !== "object" || Array.isArray(rawBody)) {
    return { statusCode: 400, body: { error: "Request body must be a JSON object with a url field" } };
  }
  const rawUrl = (rawBody as Record<string, unknown>).url;
  if (typeof rawUrl !== "string") {
    return { statusCode: 400, body: { error: "url must be a string" } };
  }

  try {
    parseTrustedGoogleMapsUrl(rawUrl);
  } catch (error) {
    return {
      statusCode: 400,
      body: { error: error instanceof Error ? error.message : "Invalid Google Maps URL" },
    };
  }

  if (options.consumeQuota) {
    const quota = options.consumeQuota();
    if (!quota.allowed) {
      return {
        statusCode: 429,
        retryAfterSeconds: quota.retryAfterSeconds,
        body: {
          error: "Too many Google Maps list import requests. Please retry shortly.",
          retryAfterSeconds: quota.retryAfterSeconds,
        },
      };
    }
  }

  const fetchImpl = options.fetchImpl ?? fetch;
  const timeoutMs = options.timeoutMs ?? GOOGLE_MAPS_LIST_TIMEOUT_MS;

  try {
    const { resolvedUrl, listId, sourceKind } = await expandGoogleMapsListUrl(rawUrl, { fetchImpl, timeoutMs });
    if (sourceKind === "maps_placelist") {
      const parsed = await fetchEntityListPayload(listId, fetchImpl, timeoutMs);
      return { statusCode: 200, body: parsed };
    }

    // Google Collections backed by Maps lists often resolve cleanly via entitylist/getlist.
    if (SAFE_LIST_ID_RE.test(listId)) {
      try {
        const parsed = await fetchEntityListPayload(listId, fetchImpl, timeoutMs);
        return { statusCode: 200, body: parsed };
      } catch {
        // Fall back to public Collection HTML parsing when entitylist/getlist does not serve this collection.
      }
    }

    const parsed = await fetchPublicCollectionHtml(resolvedUrl, fetchImpl, timeoutMs);
    return { statusCode: 200, body: parsed };
  } catch (error) {
    if (error instanceof GoogleMapsListInputError) {
      return { statusCode: 400, body: { error: error.message } };
    }
    if (error instanceof GoogleMapsListUnreadableError) {
      return { statusCode: 422, body: { error: error.message } };
    }
    return {
      statusCode: 422,
      body: {
        error: "Could not read this Google Maps list. Make sure link sharing is set to Public, then try again.",
      },
    };
  }
}
