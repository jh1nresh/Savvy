import { createHash } from "node:crypto";
import { constants } from "node:fs";
import { open } from "node:fs/promises";
import { dirname, join } from "node:path";
import { isInsideMainlandChinaTerritory } from "./chinaTerritory.js";
import { isCatalogDestinationID, matchesCatalogDestination } from "./publicDiscoveryCatalog.js";

const platforms = ["instagram", "threads", "xiaohongshu"] as const;
export type PublicDiscoveryPlatform = typeof platforms[number];
export type PublicDiscoveryCoordinateSystem = "WGS84" | "GCJ02";
export type PublicDiscoveryPlace = {
  provider: "apple_maps" | "amap" | "google_places" | "taipei_catalog"; providerPlaceID: string; name: string; address: string;
  latitude: number; longitude: number; coordinateSystem: PublicDiscoveryCoordinateSystem; category: string;
};
export type PublicDiscoveryPost = {
  id: string; platform: PublicDiscoveryPlatform; sourceURL: string;
  authorName: string | null; authorHandle: string | null; title: string; publishedAt: string | null;
  verifiedAt: string; visibility: "public"; locationEvidence: "explicit_geotag" | "reviewed_match";
  cover: { url: string; expiresAt: string; permission: "author" | "provider" } | null;
  place: PublicDiscoveryPlace;
  publishedOn?: string;
  visibleUntil?: string;
  multiVenue?: true;
  highlightRank?: number;
};
export type PublicDiscoveryCoverage = {
  platform: PublicDiscoveryPlatform; status: "connected" | "not_connected"; indexedPostCount: number;
};
export type PublicDiscoveryGoogleAlias = {
  googlePlaceID: string; provider: Exclude<PublicDiscoveryPlace["provider"], "taipei_catalog">; providerPlaceID: string;
};
type PublicDiscoveryAppleAlias = { applePlaceID: string; providerPlaceID: string };
export type PublicDiscoveryCapabilities = { multiVenue?: boolean; googleVenues?: boolean; catalogVenues?: boolean; largeIndex?: boolean };
export type PublicDiscoveryIndex = {
  schemaVersion: 1; generatedAt: string; expiresAt: string;
  coverage: PublicDiscoveryCoverage[]; posts: PublicDiscoveryPost[];
  googlePlaceAliases?: PublicDiscoveryGoogleAlias[];
  applePlaceAliases?: PublicDiscoveryAppleAlias[];
};
export type PublicDiscoveryResponse = Omit<PublicDiscoveryIndex, "googlePlaceAliases" | "applePlaceAliases"> & {
  indexRevision: string; nextCursor: string | null; googlePlaceMatch?: PublicDiscoveryGoogleAlias;
};
export const publicDiscoveryMaxFileBytes = 6 * 1_024 * 1_024;
export const publicDiscoveryMaxPosts = 5_000;
const day = 24 * 60 * 60 * 1_000;

export class PublicDiscoveryError extends Error {
  readonly code: "public_discovery_unavailable" | "public_discovery_invalid_query";
  constructor(readonly statusCode: 400 | 503) {
    super(statusCode === 503 ? "Public discovery is unavailable." : "Invalid public discovery query or cursor.");
    this.name = "PublicDiscoveryError";
    this.code = statusCode === 503 ? "public_discovery_unavailable" : "public_discovery_invalid_query";
  }
}

function invalid(): never { throw new PublicDiscoveryError(503); }
function queryInvalid(): never { throw new PublicDiscoveryError(400); }
function record(value: unknown, required: string[], optional: string[] = []): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)
    || ![Object.prototype, null].includes(Object.getPrototypeOf(value))) return invalid();
  const object = value as Record<string, unknown>;
  if (Object.keys(object).some(key => !required.includes(key) && !optional.includes(key))
    || required.some(key => !Object.hasOwn(object, key))) return invalid();
  return object;
}
function text(value: unknown, max: number, allowEmpty = false): string {
  if (typeof value !== "string" || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/u.test(value)) return invalid();
  const clean = value.trim();
  if (!allowEmpty && !clean) return invalid();
  // UTF-16 code-unit length is always >= Unicode code-point count; skip Array.from allocation on the fast path.
  if (clean.length > max && Array.from(clean).length > max) return invalid();
  return clean;
}
function nullableText(value: unknown, max: number): string | null {
  return value === null ? null : text(value, max, true) || null;
}
export function timestamp(value: unknown): string {
  if (typeof value !== "string") return invalid();
  const match = /^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,3}))?Z$/.exec(value);
  if (!match) return invalid();
  const canonical = `${match[1]}.${(match[2] ?? "").padEnd(3, "0")}Z`;
  const time = Date.parse(canonical);
  if (!Number.isFinite(time) || new Date(time).toISOString() !== canonical) return invalid();
  return canonical;
}

export function publicationDay(value: unknown): string {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return invalid();
  timestamp(`${value}T00:00:00Z`);
  return value;
}
function hasSecretParameters(url: URL): boolean {
  const sensitive = /token|auth|credential|password|passwd|cookie|session|secret|api[_-]?key|^key$/i;
  const fragment = new URLSearchParams(url.hash.slice(1));
  return [...url.searchParams.keys(), ...fragment.keys()].some(key => sensitive.test(key));
}
function webURL(value: unknown, max: number): URL {
  const raw = text(value, max);
  let url: URL;
  try { url = new URL(raw); } catch { return invalid(); }
  if (url.protocol !== "https:" || url.username || url.password || url.port || !url.hostname
    || hasSecretParameters(url)) return invalid();
  return url;
}
const threadsHosts = ["threads.com", "www.threads.com", "threads.net", "www.threads.net"];

export function canonicalSource(value: unknown, platform: PublicDiscoveryPlatform): { url: string; postID: string } {
  const url = webURL(value, 2_048);
  const host = url.hostname.toLowerCase();
  let match: RegExpExecArray | null;
  if (platform === "instagram" && ["instagram.com", "www.instagram.com"].includes(host)) {
    match = /^\/(p|reel|reels|tv)\/([A-Za-z0-9_-]{1,100})\/?$/.exec(url.pathname);
    if (match) return { url: `https://www.instagram.com/${match[1] === "reels" ? "reel" : match[1]}/${match[2]}/`, postID: match[2] };
  } else if (platform === "threads" && threadsHosts.includes(host)) {
    match = /^\/@([A-Za-z0-9._]{1,100})\/post\/([A-Za-z0-9_-]{1,100})\/?$/.exec(url.pathname);
    if (match) return { url: `https://www.threads.com/@${match[1]}/post/${match[2]}`, postID: match[2] };
  } else if (platform === "xiaohongshu" && ["xiaohongshu.com", "www.xiaohongshu.com"].includes(host)) {
    match = /^\/(?:explore|discovery\/item)\/([a-fA-F0-9]{24})\/?$/.exec(url.pathname);
    if (match) return { url: `https://www.xiaohongshu.com/explore/${match[1].toLowerCase()}`, postID: match[1].toLowerCase() };
  }
  return invalid();
}

/** Search indexes may append a caption slug to an otherwise exact Threads post. */
export function canonicalIndexedThreadsSource(value: unknown): { url: string; postID: string } | undefined {
  try {
    const url = webURL(value, 2_048);
    const match = /^\/@([A-Za-z0-9._]{1,100})\/post\/([A-Za-z0-9_-]{1,100})(?:\/[^/]+)?\/?$/.exec(url.pathname);
    if (!match) return;
    url.pathname = `/@${match[1]!.toLowerCase()}/post/${match[2]}`;
    return canonicalSource(url.href, "threads");
  } catch {
    return;
  }
}

function cover(value: unknown, platform: PublicDiscoveryPlatform, now: number): PublicDiscoveryPost["cover"] {
  if (value === null || value === undefined) return null;
  const input = record(value, ["url", "expiresAt", "permission"]);
  const url = webURL(input.url, 4_096);
  const host = url.hostname;
  const under = (domain: string) => host === domain || host.endsWith(`.${domain}`);
  const recognized = platform === "xiaohongshu"
    ? under("xhscdn.com") || /^(?:ci|sns-(?:img|webpic)(?:-[a-z0-9]+)*)\.xiaohongshu\.com$/.test(host)
    : under("cdninstagram.com") || under("fbcdn.net");
  const expiresAt = timestamp(input.expiresAt);
  if (!recognized || url.pathname === "/" || Date.parse(expiresAt) <= now
    || typeof input.permission !== "string" || !["author", "provider"].includes(input.permission)) return invalid();
  return { url: url.href, expiresAt, permission: input.permission as "author" | "provider" };
}
export function validatePublicDiscoveryPlace(value: unknown): PublicDiscoveryPlace {
  const input = record(value, ["provider", "providerPlaceID", "name", "address", "latitude", "longitude", "coordinateSystem", "category"]);
  const provider = input.provider;
  const coordinateSystem = input.coordinateSystem === "GCJ-02" ? "GCJ02" : input.coordinateSystem;
  const validCoordinateSystem = coordinateSystem === "WGS84"
    || (provider === "amap" && coordinateSystem === "GCJ02");
  if ((provider !== "apple_maps" && provider !== "amap" && provider !== "google_places" && provider !== "taipei_catalog")
    || !validCoordinateSystem
    || typeof input.latitude !== "number" || typeof input.longitude !== "number"
    || !Number.isFinite(input.latitude) || !Number.isFinite(input.longitude)
    || input.latitude < -90 || input.latitude > 90 || input.longitude < -180 || input.longitude > 180
    || (input.latitude === 0 && input.longitude === 0)) return invalid();
  if (provider === "taipei_catalog" && !matchesCatalogDestination(input)) return invalid();
  const providerPlaceID = text(input.providerPlaceID, 200);
  if (provider === "google_places" && !isPublicDiscoveryGoogleID(input.providerPlaceID)) return invalid();
  return {
    provider, providerPlaceID,
    name: text(input.name, 80), address: text(input.address, 500),
    latitude: input.latitude === 0 ? 0 : input.latitude, longitude: input.longitude === 0 ? 0 : input.longitude,
    coordinateSystem, category: text(input.category, 80),
  };
}

/** Pure validation for operator tooling/fixtures; never consults accounts or performs acquisition. */
export function validatePublicDiscoveryManifest(value: unknown, now = new Date()): PublicDiscoveryIndex {
  return parsePublicDiscoveryManifest(value, now, "strict");
}

/** Validate the original snapshot, then retain only the sources still current. */
export function projectCurrentPublicDiscoveryManifest(value: unknown, now = new Date()): PublicDiscoveryIndex {
  return parsePublicDiscoveryManifest(value, now, "published");
}

/** For the local compiler only. Check archived identities, then emit current sources. */
export function projectReviewedPublicDiscoveryManifest(value: unknown, now: Date): PublicDiscoveryIndex {
  return parsePublicDiscoveryManifest(value, now, "reviewArchive");
}

function parsePublicDiscoveryManifest(value: unknown, now: Date,
                                      mode: "strict" | "published" | "reviewArchive" | "serving",
                                      sharded = false): PublicDiscoveryIndex {
  const time = now.getTime();
  if (!Number.isFinite(time)) return invalid();
  const input = record(value, ["schemaVersion", "generatedAt", "expiresAt", "coverage", "posts"], ["googlePlaceAliases", "applePlaceAliases"]);
  const generatedAt = timestamp(input.generatedAt), expiresAt = timestamp(input.expiresAt);
  const generated = Date.parse(generatedAt), expires = Date.parse(expiresAt);
  if (input.schemaVersion !== 1 || generated > time || generated + day <= time
    || expires <= time || expires <= generated || expires > generated + day
    || !Array.isArray(input.coverage) || input.coverage.length !== 3
    || !Array.isArray(input.posts) || (!sharded && input.posts.length > publicDiscoveryMaxPosts)) return invalid();
  // Validate the entire artifact as it existed at publication before omitting old rows.
  const sourceValidationTime = mode === "published" || mode === "serving" ? generated : time;
  const statuses = new Map<PublicDiscoveryPlatform, PublicDiscoveryCoverage["status"]>();
  for (const entry of input.coverage) {
    const row = record(entry, ["platform", "status"]);
    if (!platforms.includes(row.platform as PublicDiscoveryPlatform) || statuses.has(row.platform as PublicDiscoveryPlatform)
      || typeof row.status !== "string" || !["connected", "not_connected"].includes(row.status)) return invalid();
    statuses.set(row.platform as PublicDiscoveryPlatform, row.status as PublicDiscoveryCoverage["status"]);
  }
  const associationIDs = new Set<string>(), identities = new Map<string, string>();
  const highlightSlots = new Set<string>();
  const originals = new Map<string, { signature: string; multiVenue: boolean }>();
  const validatedPosts = input.posts.map((value): PublicDiscoveryPost => {
    const row = record(value, ["id", "platform", "sourceURL", "authorName", "authorHandle", "title", "publishedAt", "verifiedAt", "visibility", "locationEvidence", "place"], ["cover", "multiVenue", "highlightRank", "publishedOn", "visibleUntil"]);
    const platform = row.platform as PublicDiscoveryPlatform;
    if (!platforms.includes(platform) || statuses.get(platform) !== "connected" || row.visibility !== "public"
      || typeof row.locationEvidence !== "string" || !["explicit_geotag", "reviewed_match"].includes(row.locationEvidence)) return invalid();
    const source = canonicalSource(row.sourceURL, platform), id = text(row.id, 120);
    if (id !== `${platform}:${source.postID}`
      || (row.multiVenue !== undefined && (row.multiVenue !== true || row.locationEvidence !== "reviewed_match"))) return invalid();
    const verifiedAt = timestamp(row.verifiedAt), verified = Date.parse(verifiedAt);
    const visibleUntil = row.visibleUntil === undefined ? undefined : timestamp(row.visibleUntil);
    if (visibleUntil !== undefined && (row.locationEvidence !== "reviewed_match"
      || (mode !== "reviewArchive" && Date.parse(visibleUntil) <= sourceValidationTime))) return invalid();
    const publishedAt = row.publishedAt === null ? null : timestamp(row.publishedAt);
    const publishedOn = row.publishedOn === undefined ? undefined : publicationDay(row.publishedOn);
    if (verified > generated || (mode !== "reviewArchive" && verified + day <= sourceValidationTime)
      || (publishedAt !== null && Date.parse(publishedAt) > verified)
      || (publishedOn !== undefined && (publishedAt !== null || publishedOn > verifiedAt.slice(0, 10)))) return invalid();
    const venue = validatePublicDiscoveryPlace(row.place), key = JSON.stringify([venue.provider, venue.providerPlaceID]);
    if (row.multiVenue === true && !isPublicDiscoveryVenueID(venue.providerPlaceID)) return invalid();
    const associationID = JSON.stringify([id, key]);
    if (associationIDs.has(associationID)) return invalid();
    associationIDs.add(associationID);
    const highlightRank = row.highlightRank;
    if (highlightRank !== undefined) {
      if (typeof highlightRank !== "number" || ![1, 2, 3].includes(highlightRank)) return invalid();
      const slot = JSON.stringify([key, highlightRank]);
      if (highlightSlots.has(slot)) return invalid();
      highlightSlots.add(slot);
    }
    const authorName = nullableText(row.authorName, 80), authorHandle = nullableText(row.authorHandle, 100);
    const originalSignature = JSON.stringify([source.url, authorName, authorHandle, publishedAt, publishedOn]);
    const prior = originals.get(id);
    if (prior && (!prior.multiVenue || row.multiVenue !== true || prior.signature !== originalSignature)) return invalid();
    originals.set(id, { signature: originalSignature, multiVenue: row.multiVenue === true });
    const signature = JSON.stringify(venue);
    if (identities.has(key) && identities.get(key) !== signature) return invalid();
    identities.set(key, signature);
    return { id, platform, sourceURL: source.url, authorName, authorHandle, title: text(row.title, 160, true), publishedAt,
      verifiedAt, visibility: "public", locationEvidence: row.locationEvidence as PublicDiscoveryPost["locationEvidence"],
      cover: cover(row.cover, platform, sourceValidationTime), place: venue,
      ...(publishedOn === undefined ? {} : { publishedOn }),
      ...(visibleUntil === undefined ? {} : { visibleUntil }),
      ...(row.multiVenue === true ? { multiVenue: true } : {}),
      ...(highlightRank === undefined ? {} : { highlightRank }) };
  });
  const validatedAliases = validatedGoogleAliases(input.googlePlaceAliases, identities, sharded);
  const validatedAppleAliases = validateAppleAliases(input.applePlaceAliases, identities, sharded);
  const scheduledPosts = mode === "strict" ? validatedPosts
    : validatedPosts.filter(post => !publicDiscoveryPostHasEnded(post, time));
  const posts = mode === "strict" ? scheduledPosts : scheduledPosts
    .filter(post => Date.parse(post.verifiedAt) + day > time)
    .map(post => post.cover && Date.parse(post.cover.expiresAt) <= time ? { ...post, cover: null } : post);
  if (mode === "serving" && scheduledPosts.length > 0 && posts.length === 0) return invalid();
  posts.sort((a, b) => compareText(b.verifiedAt, a.verifiedAt) || compareText(a.id, b.id)
    || compareText(a.place.provider, b.place.provider) || compareText(a.place.providerPlaceID, b.place.providerPlaceID));
  const platformCounts: Record<PublicDiscoveryPlatform, number> = { instagram: 0, threads: 0, xiaohongshu: 0 };
  const activeVenues = new Set<string>();
  for (const post of posts) {
    platformCounts[post.platform] += 1;
    activeVenues.add(`${post.place.provider}\u0000${post.place.providerPlaceID}`);
  }
  const coverage = platforms.map(platform => ({ platform, status: statuses.get(platform)!,
    indexedPostCount: platformCounts[platform] }));
  const googlePlaceAliases = validatedAliases.filter(alias => activeVenues.has(`${alias.provider}\u0000${alias.providerPlaceID}`));
  const applePlaceAliases = validatedAppleAliases.filter(alias => activeVenues.has(`apple_maps\u0000${alias.providerPlaceID}`));
  return { schemaVersion: 1, generatedAt, expiresAt, coverage, posts,
    ...(googlePlaceAliases.length ? { googlePlaceAliases } : {}),
    ...(applePlaceAliases.length ? { applePlaceAliases } : {}) };
}

function compareText(a: string, b: string): number { return a < b ? -1 : a > b ? 1 : 0; }

type Bounds = [number, number, number, number];
type VenueFilter = [PublicDiscoveryPlace["provider"], string];

export function isPublicDiscoveryVenueID(value: unknown): value is string {
  return typeof value === "string" && value.length >= 1 && value.length <= 200 && !/[^!-~]|,/.test(value);
}

export function isPublicDiscoveryGoogleID(value: unknown): value is string {
  return typeof value === "string" && value.length >= 1 && value.length <= 180 && !/[^A-Za-z0-9_-]/.test(value);
}

function validatedGoogleAliases(value: unknown, venues: Map<string, string>, sharded: boolean): PublicDiscoveryGoogleAlias[] {
  if (value === undefined) return [];
  if (!Array.isArray(value) || (!sharded && value.length > 5_000)) return invalid();
  const ids = new Set<string>();
  const aliases = value.map((entry): PublicDiscoveryGoogleAlias => {
    const { googlePlaceID, provider, providerPlaceID } = record(entry, ["googlePlaceID", "provider", "providerPlaceID"]);
    if (!isPublicDiscoveryGoogleID(googlePlaceID) || ids.has(googlePlaceID)
      || (provider !== "apple_maps" && provider !== "amap" && provider !== "google_places") || !isPublicDiscoveryVenueID(providerPlaceID)
      || venues.has(JSON.stringify(["google_places", googlePlaceID]))
      || !venues.has(JSON.stringify([provider, providerPlaceID]))) return invalid();
    ids.add(googlePlaceID);
    return { googlePlaceID, provider, providerPlaceID };
  });
  return aliases.sort((a, b) => a.googlePlaceID < b.googlePlaceID ? -1 : a.googlePlaceID > b.googlePlaceID ? 1 : 0);
}

function validateAppleAliases(value: unknown, venues: Map<string, string>, sharded: boolean): PublicDiscoveryAppleAlias[] {
  if (value === undefined) return [];
  if (!Array.isArray(value) || (!sharded && value.length > publicDiscoveryMaxPosts)) return invalid();
  const ids = new Set<string>();
  const aliases = value.map((entry): PublicDiscoveryAppleAlias => {
    const { applePlaceID, providerPlaceID } = record(entry, ["applePlaceID", "providerPlaceID"]);
    if (!isPublicDiscoveryVenueID(applePlaceID) || !isPublicDiscoveryVenueID(providerPlaceID) || ids.has(applePlaceID)
      || venues.has(JSON.stringify(["apple_maps", applePlaceID]))
      || !venues.has(JSON.stringify(["apple_maps", providerPlaceID]))) return invalid();
    ids.add(applePlaceID);
    return { applePlaceID, providerPlaceID };
  });
  return aliases.sort((a, b) => compareText(a.applePlaceID, b.applePlaceID));
}

function query(url: URL, catalogVenues: boolean): { bounds: Bounds; venue: VenueFilter | null; limit: number; cursor: string | null } {
  const keys = [...url.searchParams.keys()];
  if (keys.some(key => !["bbox", "provider", "placeID", "limit", "cursor"].includes(key))
    || new Set(keys).size !== keys.length) return queryInvalid();
  const provider = url.searchParams.get("provider"), placeID = url.searchParams.get("placeID");
  let venue: VenueFilter | null = null;
  if (provider !== null || placeID !== null) {
    if (provider === "google_places" && isPublicDiscoveryGoogleID(placeID)) venue = [provider, placeID];
    else if (catalogVenues && provider === "taipei_catalog" && isCatalogDestinationID(placeID)) {
      venue = [provider, placeID];
    } else if ((provider === "apple_maps" || provider === "amap") && isPublicDiscoveryVenueID(placeID)) {
      venue = [provider, placeID];
    } else return queryInvalid();
  }
  const raw = url.searchParams.get("bbox");
  if (!raw || raw.length > 300) return queryInvalid();
  const pieces = raw.split(",").map(value => value.trim());
  const number = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i;
  if (pieces.length !== 4 || pieces.some(value => !number.test(value))) return queryInvalid();
  const bounds = pieces.map(value => Number(value) || 0) as Bounds;
  const [west, south, east, north] = bounds;
  if (bounds.some(value => !Number.isFinite(value)) || west < -180 || west > 180 || east < -180 || east > 180
    || south < -90 || south > 90 || north < -90 || north > 90 || south >= north) return queryInvalid();
  const rawLimit = url.searchParams.get("limit") ?? "30";
  if (!/^[1-9]\d?$/.test(rawLimit) || Number(rawLimit) > 50) return queryInvalid();
  const cursor = url.searchParams.get("cursor");
  if (cursor !== null && !/^[A-Za-z0-9_-]{43}$/.test(cursor)) return queryInvalid();
  return { bounds, venue, limit: Number(rawLimit), cursor };
}
const krasovskySemiMajorAxis = 6_378_245.0;
const krasovskyEccentricitySquared = 0.00669342162296594323;

function gcj02Delta(latitude: number, longitude: number): { latitude: number; longitude: number } {
  const x = longitude - 105.0;
  const y = latitude - 35.0;
  let dLat = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
  dLat += ((20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0) / 3.0;
  dLat += ((20.0 * Math.sin(y * Math.PI) + 40.0 * Math.sin((y / 3.0) * Math.PI)) * 2.0) / 3.0;
  dLat += ((160.0 * Math.sin((y / 12.0) * Math.PI) + 320.0 * Math.sin((y * Math.PI) / 30.0)) * 2.0) / 3.0;

  let dLon = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
  dLon += ((20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0) / 3.0;
  dLon += ((20.0 * Math.sin(x * Math.PI) + 40.0 * Math.sin((x / 3.0) * Math.PI)) * 2.0) / 3.0;
  dLon += ((150.0 * Math.sin((x / 12.0) * Math.PI) + 300.0 * Math.sin((x / 30.0) * Math.PI)) * 2.0) / 3.0;

  const radLat = (latitude / 180.0) * Math.PI;
  const sinLat = Math.sin(radLat);
  const magic = 1.0 - krasovskyEccentricitySquared * sinLat * sinLat;
  const sqrtMagic = Math.sqrt(magic);
  return {
    latitude: (dLat * 180.0) / (((krasovskySemiMajorAxis * (1.0 - krasovskyEccentricitySquared)) / (magic * sqrtMagic)) * Math.PI),
    longitude: (dLon * 180.0) / ((krasovskySemiMajorAxis / sqrtMagic) * Math.cos(radLat) * Math.PI),
  };
}

/** Mainland China boundary delegated to unified chinaTerritory.ts polygon (excludes TW/HK/Macau/KR/JP/SE-Asia/India while keeping Shenzhen & Zhuhai). */
export function isInsideMainlandChinaBoundary(latitude: number, longitude: number): boolean {
  return isInsideMainlandChinaTerritory(latitude, longitude);
}

/** Forward WGS-84 -> GCJ-02 transform matching iOS ChinaCoordinateTransform.wgs84ToGCJ02. */
export function wgs84ToGcj02(latitude: number, longitude: number): { latitude: number; longitude: number } {
  if (!isInsideMainlandChinaBoundary(latitude, longitude)) {
    return { latitude, longitude };
  }
  const delta = gcj02Delta(latitude, longitude);
  return {
    latitude: latitude + delta.latitude,
    longitude: longitude + delta.longitude,
  };
}

/** Inverse GCJ-02 -> WGS-84 transform matching iOS ChinaCoordinateTransform.gcj02ToWGS84. */
export function gcj02ToWgs84(latitude: number, longitude: number): { latitude: number; longitude: number } {
  if (!isInsideMainlandChinaBoundary(latitude, longitude)) {
    return { latitude, longitude };
  }
  let wgsLat = latitude;
  let wgsLon = longitude;
  for (let i = 0; i < 6; i += 1) {
    const delta = gcj02Delta(wgsLat, wgsLon);
    const errLat = (wgsLat + delta.latitude) - latitude;
    const errLon = (wgsLon + delta.longitude) - longitude;
    wgsLat -= errLat;
    wgsLon -= errLon;
    if (Math.abs(errLat) < 1e-9 && Math.abs(errLon) < 1e-9) break;
  }
  return { latitude: wgsLat, longitude: wgsLon };
}

function cursorFor(indexRevision: string, bounds: Bounds, venue: VenueFilter | null, limit: number, offset: number): string {
  const scope = venue === null ? [indexRevision, bounds, limit, offset] : [indexRevision, bounds, venue, limit, offset];
  return createHash("sha256").update(JSON.stringify(scope)).digest("base64url");
}
export async function readPublicDiscoveryBytes(filePath: string, digest?: string): Promise<Buffer> {
  const handle = await open(filePath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const before = await handle.stat();
    if (!before.isFile() || before.size < 1 || before.size > publicDiscoveryMaxFileBytes) return invalid();
    const buffer = Buffer.alloc(Math.min(before.size + 1, publicDiscoveryMaxFileBytes));
    let length = 0;
    while (length < buffer.length) {
      const { bytesRead } = await handle.read(buffer, length, buffer.length - length, length);
      if (!bytesRead) break;
      length += bytesRead;
    }
    const after = await handle.stat();
    if (length !== before.size || after.size !== before.size || after.mtimeMs !== before.mtimeMs) return invalid();
    const bytes = buffer.subarray(0, length);
    if (digest !== undefined && createHash("sha256").update(bytes).digest("hex") !== digest) return invalid();
    return bytes;
  } finally { await handle.close(); }
}

export async function readPublicDiscoveryFile(filePath: string, digest?: string): Promise<unknown> {
  const bytes = await readPublicDiscoveryBytes(filePath, digest);
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
}

export function publicDiscoveryPostHasEnded(post: PublicDiscoveryPost, time: number): boolean {
  return post.visibleUntil !== undefined && Date.parse(post.visibleUntil) <= time;
}

export function publicDiscoveryPagePost({ visibleUntil: _visibleUntil, ...post }: PublicDiscoveryPost) {
  return post;
}

type DiscoveryShard = Omit<PublicDiscoveryIndex, "coverage"> & {
  coverage: Pick<PublicDiscoveryCoverage, "platform" | "status">[];
};

export function combinePublicDiscoveryShards(parts: DiscoveryShard[], now: Date): PublicDiscoveryIndex {
  const first = parts[0];
  if (!first) return invalid();
  const { generatedAt, expiresAt } = first;
  if (parts.some(part => part.generatedAt !== generatedAt || part.expiresAt !== expiresAt)) return invalid();
  const coverage = platforms.map(platform => ({
    platform, status: parts.some(part => part.coverage.some(row => row.platform === platform && row.status === "connected"))
      ? "connected" : "not_connected",
  }));
  return parsePublicDiscoveryManifest({ schemaVersion: 1, generatedAt, expiresAt, coverage,
    posts: parts.flatMap(part => part.posts),
    googlePlaceAliases: parts.flatMap(part => part.googlePlaceAliases ?? []),
    applePlaceAliases: parts.flatMap(part => part.applePlaceAliases ?? []),
  }, now, "serving", true);
}

function projectionDeadline(index: PublicDiscoveryIndex, posts = index.posts): number {
  let deadline = Date.parse(index.expiresAt);
  for (const post of posts) {
    deadline = Math.min(deadline, Date.parse(post.verifiedAt) + day);
    if (post.visibleUntil) deadline = Math.min(deadline, Date.parse(post.visibleUntil));
    if (post.cover) deadline = Math.min(deadline, Date.parse(post.cover.expiresAt));
  }
  return deadline;
}

type CatalogProjection = {
  filePath: string;
  shardKey: string;
  projectedAt: number;
  deadline: number;
  index: PublicDiscoveryIndex;
  revisions: Map<string, string>;
};

let cachedProjection: CatalogProjection | undefined;

export function publicDiscoveryShardDigests(value: unknown): string[] {
  const { schemaVersion, shards } = record(value, ["schemaVersion", "shards"]);
  if (schemaVersion !== 2 || !Array.isArray(shards) || shards.length === 0 || new Set(shards).size !== shards.length
    || !shards.every(digest => typeof digest === "string" && /^[a-f0-9]{64}$/.test(digest))) return invalid();
  return shards;
}

async function readPublicDiscoveryIndex(filePath: string, requestedTime?: Date) {
  const contents = await readPublicDiscoveryFile(filePath);
  if (!contents || typeof contents !== "object" || !("schemaVersion" in contents) || contents.schemaVersion !== 2) {
    const now = requestedTime ?? new Date();
    return { now, index: parsePublicDiscoveryManifest(contents, now, "serving"), sharded: false };
  }
  const shards = publicDiscoveryShardDigests(contents);
  const shardKey = JSON.stringify(shards);
  const directory = dirname(filePath);
  const cached = cachedProjection;
  if (cached?.filePath === filePath && cached.shardKey === shardKey) {
    // Immutable filenames still need a byte-for-byte check. Missing, replaced,
    // or unreadable files must not silently fall back to an older projection.
    for (const digest of shards) await readPublicDiscoveryBytes(join(directory, digest + ".json"), digest);
    const now = requestedTime ?? new Date();
    if (cached.projectedAt <= now.getTime() && now.getTime() < cached.deadline) {
      return { now, index: cached.index, sharded: true, revisions: cached.revisions };
    }
  }
  const parts: PublicDiscoveryIndex[] = [];
  for (const digest of shards) {
    const raw = await readPublicDiscoveryFile(join(directory, digest + ".json"), digest);
    const { generatedAt } = record(raw, ["schemaVersion", "generatedAt", "expiresAt", "coverage", "posts"], ["googlePlaceAliases", "applePlaceAliases"]);
    // Check every shard at publication before dropping any old posts from the combined index.
    parts.push(validatePublicDiscoveryManifest(raw, new Date(timestamp(generatedAt))));
  }
  const now = requestedTime ?? new Date();
  const index = combinePublicDiscoveryShards(parts, now);
  const revisions = new Map<string, string>();
  cachedProjection = { filePath, shardKey, projectedAt: now.getTime(), deadline: projectionDeadline(index), index, revisions };
  return { now, index, sharded: true, revisions };
}

export async function indexedPublicPlatforms(
  filePath: string, place: PublicDiscoveryPlace, now?: Date,
): Promise<ReadonlySet<PublicDiscoveryPlatform>> {
  const { index } = await readPublicDiscoveryIndex(filePath, now);
  return new Set(index.posts.filter(post => post.place.provider === place.provider
    && post.place.providerPlaceID === place.providerPlaceID).map(post => post.platform));
}

export function parsePublicDiscoveryQuery(url: URL, catalogVenues: boolean): { bounds: Bounds; venue: VenueFilter | null; limit: number; cursor: string | null } {
  return query(url, catalogVenues);
}

type CapabilityStats = {
  visibleCount: number;
  visibleDeadline: number;
  visibleCoverageCounts: Record<PublicDiscoveryPlatform, number>;
  catalogPlatformCounts: Record<PublicDiscoveryPlatform, number>;
};

type IndexDerivedCache = {
  postCount: number;
  wgsLat: Float64Array;
  wgsLon: Float64Array;
  postDeadlines: Float64Array;
  indexExpiresMs: number;
  hasTaipeiCatalog: boolean;
  hasDuplicatePostIds: boolean;
  postsByVenue: Map<string, number[]>;
  capabilityStats: Map<string, CapabilityStats>;
  googleAliasById: Map<string, PublicDiscoveryGoogleAlias>;
  appleAliasById: Map<string, PublicDiscoveryAppleAlias>;
  revisions: Map<string, string>;
  cursorOffsets: Map<string, number>;
};

const derivedIndexCache = new WeakMap<PublicDiscoveryIndex, IndexDerivedCache>();

function getDerivedIndexCache(index: PublicDiscoveryIndex): IndexDerivedCache {
  const existing = derivedIndexCache.get(index);
  if (existing && existing.postCount === index.posts.length) return existing;
  const count = index.posts.length;
  const wgsLat = new Float64Array(count);
  const wgsLon = new Float64Array(count);
  const postDeadlines = new Float64Array(count);
  const postsByVenue = new Map<string, number[]>();
  const seenPostIds = new Set<string>();
  const indexExpiresMs = Date.parse(index.expiresAt);
  let hasTaipeiCatalog = false;
  let hasDuplicatePostIds = false;
  for (let i = 0; i < count; i += 1) {
    const post = index.posts[i]!;
    if (!hasDuplicatePostIds) {
      if (seenPostIds.has(post.id)) hasDuplicatePostIds = true;
      else seenPostIds.add(post.id);
    }
    if (post.place.provider === "taipei_catalog") hasTaipeiCatalog = true;
    const venueKey = `${post.place.provider}\u0000${post.place.providerPlaceID}`;
    const venueBucket = postsByVenue.get(venueKey);
    if (venueBucket) venueBucket.push(i);
    else postsByVenue.set(venueKey, [i]);

    if (post.place.coordinateSystem === "GCJ02") {
      const converted = gcj02ToWgs84(post.place.latitude, post.place.longitude);
      wgsLat[i] = converted.latitude;
      wgsLon[i] = converted.longitude;
    } else {
      wgsLat[i] = post.place.latitude;
      wgsLon[i] = post.place.longitude;
    }
    let dl = Math.min(indexExpiresMs, Date.parse(post.verifiedAt) + day);
    if (post.visibleUntil) dl = Math.min(dl, Date.parse(post.visibleUntil));
    if (post.cover) dl = Math.min(dl, Date.parse(post.cover.expiresAt));
    postDeadlines[i] = dl;
  }
  const googleAliasById = new Map<string, PublicDiscoveryGoogleAlias>();
  for (const alias of index.googlePlaceAliases ?? []) {
    if (!googleAliasById.has(alias.googlePlaceID)) googleAliasById.set(alias.googlePlaceID, alias);
  }
  const appleAliasById = new Map<string, PublicDiscoveryAppleAlias>();
  for (const alias of index.applePlaceAliases ?? []) {
    if (!appleAliasById.has(alias.applePlaceID)) appleAliasById.set(alias.applePlaceID, alias);
  }
  const cache: IndexDerivedCache = {
    postCount: count,
    wgsLat,
    wgsLon,
    postDeadlines,
    indexExpiresMs,
    hasTaipeiCatalog,
    hasDuplicatePostIds,
    postsByVenue,
    capabilityStats: new Map<string, CapabilityStats>(),
    googleAliasById,
    appleAliasById,
    revisions: new Map<string, string>(),
    cursorOffsets: new Map<string, number>(),
  };
  derivedIndexCache.set(index, cache);
  return cache;
}

function getCapabilityStats(
  index: PublicDiscoveryIndex,
  derived: IndexDerivedCache,
  allowCatalog: boolean,
  allowGoogle: boolean,
  allowMultiVenue: boolean,
): CapabilityStats {
  const key = `${allowCatalog ? 1 : 0}${allowGoogle ? 1 : 0}${allowMultiVenue ? 1 : 0}`;
  const cached = derived.capabilityStats.get(key);
  if (cached) return cached;

  let visibleCount = 0;
  let visibleDeadline = derived.indexExpiresMs;
  const visiblePlatformCounts: Record<PublicDiscoveryPlatform, number> = { instagram: 0, threads: 0, xiaohongshu: 0 };
  const visiblePlatformSeen = allowMultiVenue
    ? undefined
    : {
        instagram: new Set<string>(),
        threads: new Set<string>(),
        xiaohongshu: new Set<string>(),
      };
  const catalogPlatformCounts: Record<PublicDiscoveryPlatform, number> = { instagram: 0, threads: 0, xiaohongshu: 0 };

  for (let i = 0; i < index.posts.length; i += 1) {
    const post = index.posts[i]!;
    const provider = post.place.provider;
    if (!allowCatalog && provider === "taipei_catalog") continue;
    catalogPlatformCounts[post.platform] += 1;
    if (!allowGoogle && provider === "google_places") continue;

    visibleCount += 1;
    const dl = derived.postDeadlines[i]!;
    if (dl < visibleDeadline) visibleDeadline = dl;
    if (allowMultiVenue) {
      visiblePlatformCounts[post.platform] += 1;
    } else {
      visiblePlatformSeen![post.platform].add(post.id);
    }
  }

  const stats: CapabilityStats = {
    visibleCount,
    visibleDeadline,
    visibleCoverageCounts: allowMultiVenue
      ? visiblePlatformCounts
      : {
          instagram: visiblePlatformSeen!.instagram.size,
          threads: visiblePlatformSeen!.threads.size,
          xiaohongshu: visiblePlatformSeen!.xiaohongshu.size,
        },
    catalogPlatformCounts,
  };
  derived.capabilityStats.set(key, stats);
  return stats;
}

function lonInBounds(lon: number, west: number, east: number): boolean {
  return west <= east ? lon >= west && lon <= east : lon >= west || lon <= east;
}

function coordsInBounds(latitude: number, longitude: number, west: number, south: number, east: number, north: number): boolean {
  if (latitude < south || latitude > north) return false;
  return lonInBounds(longitude, west, east) || (Math.abs(longitude) === 180 && lonInBounds(-longitude, west, east));
}

export function servePublicDiscoveryIndex(
  index: PublicDiscoveryIndex,
  url: URL,
  now: Date,
  options: PublicDiscoveryCapabilities = {},
  sharded = false,
  revisions?: Map<string, string>,
): PublicDiscoveryResponse {
  const { bounds, venue, limit, cursor } = query(url, options.catalogVenues === true);
  const derived = getDerivedIndexCache(index);
  const revisionCache = revisions ?? derived.revisions;
  const allowCatalog = options.catalogVenues === true;
  const allowGoogle = options.googleVenues === true;
  const allowMultiVenue = options.multiVenue === true;

  const hasExcludedCatalog = !allowCatalog && derived.hasTaipeiCatalog;
  const stats = getCapabilityStats(index, derived, allowCatalog, allowGoogle, allowMultiVenue);
  const revisionKey = `${allowCatalog ? 1 : 0}${allowGoogle ? 1 : 0}${allowMultiVenue ? 1 : 0}${sharded && options.largeIndex ? 1 : 0}`;
  let indexRevision = revisionCache.get(revisionKey);
  if (indexRevision === undefined) {
    let compatibleIndex = index;
    if (hasExcludedCatalog) {
      const permittedPosts = index.posts.filter(post => post.place.provider !== "taipei_catalog");
      const counts = stats.catalogPlatformCounts;
      compatibleIndex = {
        ...index,
        posts: permittedPosts,
        coverage: index.coverage.map(item => {
          const indexedPostCount = counts[item.platform];
          const status = indexedPostCount === 0 && item.indexedPostCount > 0 ? "not_connected" as const : item.status;
          return { ...item, status, indexedPostCount };
        }),
      };
    }
    const revisionPayload = allowCatalog ? [index, "catalogVenues", allowGoogle, allowMultiVenue]
      : allowGoogle ? [compatibleIndex, "googleVenues", allowMultiVenue]
      : allowMultiVenue ? [compatibleIndex, "multiVenue"] : compatibleIndex;
    indexRevision = createHash("sha256")
      .update(JSON.stringify(sharded && options.largeIndex ? [revisionPayload, "largeIndex"] : revisionPayload)).digest("hex");
    revisionCache.set(revisionKey, indexRevision);
  }

  const savedAlias = venue?.[0] === "google_places" ? derived.googleAliasById.get(venue[1]) : undefined;
  const appleAlias = venue?.[0] === "apple_maps" ? derived.appleAliasById.get(venue[1]) : undefined;
  const filter = appleAlias ? ["apple_maps", appleAlias.providerPlaceID]
    : savedAlias ? [savedAlias.provider, savedAlias.providerPlaceID] : venue;
  const retiredGoogleID = savedAlias?.provider === "google_places" ? savedAlias.googlePlaceID : undefined;
  const retiredPlaceID = appleAlias?.applePlaceID ?? retiredGoogleID;

  const { visibleCount, visibleDeadline, visibleCoverageCounts, catalogPlatformCounts } = stats;
  // Old native readers reject totals above 5,000. In a larger catalog, retain
  // exact/viewport matches by applying their limit only after scoping the query.
  const limited = sharded && !options.largeIndex && visibleCount > publicDiscoveryMaxPosts;
  const cursorScope = venue === null
    ? `${sharded ? 1 : 0}\u0000${indexRevision}\u0000${bounds[0]},${bounds[1]},${bounds[2]},${bounds[3]}\u0000${limit}`
    : `${sharded ? 1 : 0}\u0000${indexRevision}\u0000${bounds[0]},${bounds[1]},${bounds[2]},${bounds[3]}\u0000${venue[0]}:${venue[1]}\u0000${limit}`;
  const cachedCursorOffset = cursor !== null ? derived.cursorOffsets.get(`${cursorScope}\u0000${cursor}`) : undefined;
  // Stop scanning as soon as we have enough matches to serve the page + nextCursor
  // check (or the 5,000 cap when `limited` needs coverage over capped results).
  const targetSelected = limited
    ? publicDiscoveryMaxPosts
    : cursor === null
      ? limit + 1
      : cachedCursorOffset !== undefined
        ? cachedCursorOffset + limit + 1
        : undefined;

  const selected: PublicDiscoveryPost[] = [];
  const seenScopedIds = !allowMultiVenue && derived.hasDuplicatePostIds ? new Set<string>() : undefined;
  const [west, south, east, north] = bounds;

  if (filter !== null) {
    // O(1) venue lookup via pre-indexed postsByVenue instead of scanning all posts.
    const venueIndices = derived.postsByVenue.get(`${filter[0]}\u0000${filter[1]}`);
    if (venueIndices) {
      for (let k = 0; k < venueIndices.length; k += 1) {
        const i = venueIndices[k]!;
        const post = index.posts[i]!;
        const provider = post.place.provider;
        if (!allowCatalog && provider === "taipei_catalog") continue;
        if (!allowGoogle && provider === "google_places") continue;
        if (!coordsInBounds(derived.wgsLat[i]!, derived.wgsLon[i]!, west, south, east, north)) continue;
        if (seenScopedIds) {
          if (seenScopedIds.has(post.id)) continue;
          seenScopedIds.add(post.id);
        }
        selected.push(post);
        if (targetSelected !== undefined && selected.length >= targetSelected) break;
      }
    }
  } else {
    for (let i = 0; i < index.posts.length; i += 1) {
      const post = index.posts[i]!;
      const provider = post.place.provider;
      if (!allowCatalog && provider === "taipei_catalog") continue;
      if (!allowGoogle && provider === "google_places") continue;
      if (!coordsInBounds(derived.wgsLat[i]!, derived.wgsLon[i]!, west, south, east, north)) continue;
      if (seenScopedIds) {
        if (seenScopedIds.has(post.id)) continue;
        seenScopedIds.add(post.id);
      }
      selected.push(post);
      if (targetSelected !== undefined && selected.length >= targetSelected) break;
    }
  }

  const filtered = limited ? selected.slice(0, publicDiscoveryMaxPosts) : selected;

  let coverageCounts: Record<PublicDiscoveryPlatform, number>;
  if (limited) {
    if (allowMultiVenue) {
      coverageCounts = { instagram: 0, threads: 0, xiaohongshu: 0 };
      for (const post of filtered) coverageCounts[post.platform] += 1;
    } else {
      const seenPerPlatform = {
        instagram: new Set<string>(),
        threads: new Set<string>(),
        xiaohongshu: new Set<string>(),
      };
      for (const post of filtered) seenPerPlatform[post.platform].add(post.id);
      coverageCounts = {
        instagram: seenPerPlatform.instagram.size,
        threads: seenPerPlatform.threads.size,
        xiaohongshu: seenPerPlatform.xiaohongshu.size,
      };
    }
  } else {
    coverageCounts = visibleCoverageCounts;
  }

  const coverage = index.coverage.map(item => {
    const status = hasExcludedCatalog && catalogPlatformCounts[item.platform] === 0 && item.indexedPostCount > 0
      ? "not_connected" as const
      : item.status;
    return { ...item, status, indexedPostCount: coverageCounts[item.platform] };
  });

  let offset = 0;
  if (cursor !== null) {
    if (cachedCursorOffset !== undefined && cachedCursorOffset < filtered.length) {
      offset = cachedCursorOffset;
    } else {
      let found = false;
      for (let candidate = limit; candidate < filtered.length; candidate += limit) {
        if (cursorFor(indexRevision, bounds, venue, limit, candidate) === cursor) { offset = candidate; found = true; break; }
      }
      if (!found) return queryInvalid();
    }
  }
  const posts = filtered.slice(offset, offset + limit).map(publicDiscoveryPagePost);
  const deadline = Math.min(now.getTime() + 5 * 60 * 1_000, visibleDeadline);
  // Keep the requested identity in same-provider Saved responses for existing clients.
  const responsePosts = retiredPlaceID ? posts.map(post => ({
    ...post, place: { ...post.place, providerPlaceID: retiredPlaceID },
  })) : posts;
  const googlePlaceMatch = retiredGoogleID === undefined ? savedAlias : undefined;
  const nextOffset = offset + posts.length;
  const nextCursor = nextOffset < filtered.length ? cursorFor(indexRevision, bounds, venue, limit, nextOffset) : null;
  if (nextCursor !== null) {
    if (derived.cursorOffsets.size >= 512) derived.cursorOffsets.clear();
    derived.cursorOffsets.set(`${cursorScope}\u0000${nextCursor}`, nextOffset);
  }
  const response: PublicDiscoveryResponse = {
    schemaVersion: 1, indexRevision, generatedAt: index.generatedAt, expiresAt: new Date(deadline).toISOString(),
    coverage, posts: responsePosts, ...(googlePlaceMatch ? { googlePlaceMatch } : {}),
    nextCursor,
  };
  return sharded ? structuredClone(response) : response;
}

export async function listPublicDiscoveryPosts(
  url: URL, options: PublicDiscoveryCapabilities & { filePath?: string; now?: Date } = {},
): Promise<PublicDiscoveryResponse> {
  // Validate query parameters before reading files so malformed requests always return 400.
  query(url, options.catalogVenues === true);
  const filePath = options.filePath ?? process.env.SAVE_PUBLIC_DISCOVERY_INDEX_FILE;
  if (!filePath?.trim()) return invalid();
  let now: Date;
  let index: PublicDiscoveryIndex;
  let sharded: boolean;
  let revisions: Map<string, string> | undefined;
  try {
    ({ now, index, sharded, revisions } = await readPublicDiscoveryIndex(filePath, options.now));
  } catch { return invalid(); }
  return servePublicDiscoveryIndex(index, url, now, options, sharded, revisions);
}
