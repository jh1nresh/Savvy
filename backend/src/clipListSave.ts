import { freeSavedPlaceLimit } from "./savedPlaceLimit.js";

export const FREE_LIST_SAVE_LIMIT = freeSavedPlaceLimit;
export const CLIP_LIST_NEARBY_DUPLICATE_METERS = 120;
export const UNPLACED_INBOX_MARKER = "Unplaced inbox";

export type ClipListSavePlan = {
  toInsert: Record<string, unknown>[];
  overCapItems: Record<string, unknown>[];
  alreadyExisting: Record<string, unknown>[];
  newlySaved: number;
  alreadySaved: number;
  overCap: number;
  remaining: number | null;
  limit: number | null;
};

function extraPlaceIdsFrom(place: Record<string, unknown> | {
  extra_place_ids?: unknown;
  extraPlaceIds?: unknown;
}): string[] {
  const raw = "extra_place_ids" in place ? place.extra_place_ids : "extraPlaceIds" in place ? place.extraPlaceIds : undefined;
  if (!Array.isArray(raw)) return [];
  return raw
    .filter((value): value is string => typeof value === "string" && value.trim() !== "")
    .map((value) => value.trim());
}

function sourcePlaceIds(place: {
  id?: unknown;
  google_place_id?: unknown;
  provider_place_id?: unknown;
  extra_place_ids?: unknown;
  extraPlaceIds?: unknown;
}): string[] {
  const ids: string[] = [];
  const seen = new Set<string>();
  for (const value of [
    place.provider_place_id,
    place.google_place_id,
    place.id,
    ...extraPlaceIdsFrom(place),
  ]) {
    if (typeof value !== "string" || !value.trim()) continue;
    const trimmed = value.trim();
    const key = trimmed.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    ids.push(trimmed);
  }
  return ids;
}

function parseCoordinateNumber(value: unknown): number | undefined {
  if (typeof value === "number") {
    return Number.isFinite(value) ? value : undefined;
  }
  if (typeof value === "string") {
    const trimmed = value.trim();
    if (!trimmed) return undefined;
    const parsed = Number(trimmed);
    return Number.isFinite(parsed) ? parsed : undefined;
  }
  return undefined;
}

function parseFiniteCoordPair(latitude: unknown, longitude: unknown): [number, number] | undefined {
  const lat = parseCoordinateNumber(latitude);
  const lng = parseCoordinateNumber(longitude);
  if (lat === undefined || lng === undefined) return undefined;
  if (Math.abs(lat) > 90 || Math.abs(lng) > 180) return undefined;
  if (lat === 0 && lng === 0) return undefined;
  return [lat, lng];
}

function normalizedClipName(value: unknown): string {
  return typeof value === "string" ? value.trim().toLowerCase() : String(value ?? "").trim().toLowerCase();
}

export function clipListPlaceIdentities(place: {
  id?: unknown;
  name?: unknown;
  latitude?: unknown;
  longitude?: unknown;
  google_place_id?: unknown;
  provider_place_id?: unknown;
  extra_place_ids?: unknown;
  extraPlaceIds?: unknown;
}): string[] {
  const keys: string[] = [];
  if (typeof place.id === "string" && place.id.trim()) {
    keys.push(`id:${place.id.trim().toLowerCase()}`);
  }
  for (const id of sourcePlaceIds(place)) {
    const lower = id.toLowerCase();
    keys.push(`g:${lower}`);
    keys.push(`p:${lower}`);
  }
  const name = normalizedClipName(place.name);
  const coords = parseFiniteCoordPair(place.latitude, place.longitude);
  if (name && coords) {
    keys.push(`n:${name}|${coords[0].toFixed(4)}|${coords[1].toFixed(4)}`);
  }
  return keys;
}

export function existingPlaceMatchingClipIdentity(
  existingPlaces: Record<string, unknown>[],
  incoming: Record<string, unknown>,
): Record<string, unknown> | undefined {
  const incomingKeys = new Set(clipListPlaceIdentities(incoming));
  if (incomingKeys.size === 0) return undefined;
  const incomingName = normalizedClipName(incoming.name);
  const incomingCoords = incomingName ? parseFiniteCoordPair(incoming.latitude, incoming.longitude) : undefined;
  for (const row of existingPlaces) {
    if (clipListPlaceIdentities(row).some((key) => incomingKeys.has(key))) return row;
    if (incomingCoords && normalizedClipName(row.name) === incomingName) {
      const rowCoords = parseFiniteCoordPair(row.latitude, row.longitude);
      if (rowCoords && haversineMeters(incomingCoords[0], incomingCoords[1], rowCoords[0], rowCoords[1]) < CLIP_LIST_NEARBY_DUPLICATE_METERS) {
        return row;
      }
    }
  }
  return undefined;
}

export function clipListPlacesAreNearbyDuplicate(
  left: { name?: unknown; latitude?: unknown; longitude?: unknown },
  right: { name?: unknown; latitude?: unknown; longitude?: unknown },
): boolean {
  const leftName = normalizedClipName(left.name);
  if (!leftName || leftName !== normalizedClipName(right.name)) return false;
  const leftCoords = parseFiniteCoordPair(left.latitude, left.longitude);
  if (!leftCoords) return false;
  const rightCoords = parseFiniteCoordPair(right.latitude, right.longitude);
  if (!rightCoords) return false;
  return haversineMeters(leftCoords[0], leftCoords[1], rightCoords[0], rightCoords[1]) < CLIP_LIST_NEARBY_DUPLICATE_METERS;
}

function haversineMeters(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const toRad = (degrees: number) => (degrees * Math.PI) / 180;
  const earthRadiusMeters = 6_371_000;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a = Math.sin(dLat / 2) ** 2
    + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * earthRadiusMeters * Math.asin(Math.min(1, Math.sqrt(a)));
}

function isPlaceObject(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

export function isGooglePlaceId(value: string): boolean {
  const trimmed = value.trim();
  if (!trimmed) return false;
  if (/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(trimmed)) {
    return false;
  }
  return /^ChIJ/i.test(trimmed)
    || /^GhIJ/i.test(trimmed)
    || /^Eic/i.test(trimmed)
    || /^Iho/i.test(trimmed);
}

export function mergeClipListPlace(
  kept: Record<string, unknown>,
  incoming: Record<string, unknown>,
): Record<string, unknown> {
  const result = { ...kept };
  const extras = extraPlaceIdsFrom(result);
  const taken = new Set(sourcePlaceIds(result).map((value) => value.toLowerCase()));
  for (const trimmed of sourcePlaceIds(incoming)) {
    const key = trimmed.toLowerCase();
    if (taken.has(key)) continue;
    extras.push(trimmed);
    taken.add(key);
    if (
      isGooglePlaceId(trimmed)
      && (typeof result.google_place_id !== "string" || !String(result.google_place_id).trim())
    ) {
      result.google_place_id = trimmed;
    }
  }
  if (extras.length > 0) result.extra_place_ids = extras;
  for (const key of ["coordinate_system", "location_provider", "provider_map_url"] as const) {
    const current = result[key];
    const next = incoming[key];
    if ((typeof current !== "string" || !current.trim()) && typeof next === "string" && next.trim()) {
      result[key] = next;
    }
  }
  if (!result.google_place_id && typeof incoming.google_place_id === "string") {
    result.google_place_id = incoming.google_place_id;
  }
  return promoteGooglePlaceId(result);
}

export function promoteGooglePlaceId(place: Record<string, unknown>): Record<string, unknown> {
  const current = typeof place.google_place_id === "string" ? place.google_place_id.trim() : "";
  // Explicit provenance is authoritative; Google IDs are opaque and do not
  // have an exhaustive prefix grammar. UUID aliases are never Google IDs.
  if (current && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(current)) return place;
  const google = sourcePlaceIds(place).find((id) => isGooglePlaceId(id));
  if (google) return { ...place, google_place_id: google };
  if (!current) return place;
  const next = { ...place };
  delete next.google_place_id;
  return next;
}

/// Collapse transitive duplicates (A↔B↔C) into one retained item in O(N) time
/// using tombstone slots so surviving indices never shift on transitive merges.
export function uniqueClipListItems(items: unknown[]): Record<string, unknown>[] {
  const indexByKey = new Map<string, number>();
  const indicesByName = new Map<string, Set<number>>();
  const slots: Array<Record<string, unknown> | undefined> = [];
  const slotName: string[] = [];
  const slotCoords: Array<[number, number] | undefined> = [];
  const slotKeys: string[][] = [];

  const addNameIndex = (name: string, index: number): void => {
    if (!name) return;
    let bucket = indicesByName.get(name);
    if (!bucket) {
      bucket = new Set<number>();
      indicesByName.set(name, bucket);
    }
    bucket.add(index);
  };

  const removeNameIndex = (name: string, index: number): void => {
    if (!name) return;
    const bucket = indicesByName.get(name);
    if (!bucket) return;
    bucket.delete(index);
    if (bucket.size === 0) indicesByName.delete(name);
  };

  for (const raw of items) {
    if (!isPlaceObject(raw)) continue;
    const keys = clipListPlaceIdentities(raw);
    if (keys.length === 0) continue;
    const matchedSet = new Set<number>();
    for (const key of keys) {
      const idx = indexByKey.get(key);
      if (idx !== undefined && slots[idx] !== undefined) matchedSet.add(idx);
    }
    const rawName = normalizedClipName(raw.name);
    const rawCoords = rawName ? parseFiniteCoordPair(raw.latitude, raw.longitude) : undefined;
    if (rawCoords) {
      const sameNameIndices = indicesByName.get(rawName);
      if (sameNameIndices) {
        for (const index of sameNameIndices) {
          if (matchedSet.has(index)) continue;
          const itemCoords = slotCoords[index];
          if (itemCoords && haversineMeters(itemCoords[0], itemCoords[1], rawCoords[0], rawCoords[1]) < CLIP_LIST_NEARBY_DUPLICATE_METERS) {
            matchedSet.add(index);
          }
        }
      }
    }
    if (matchedSet.size === 0) {
      const index = slots.length;
      const promoted = promoteGooglePlaceId({ ...raw });
      const promotedKeys = clipListPlaceIdentities(promoted);
      slots.push(promoted);
      slotName.push(rawName);
      slotCoords.push(rawCoords);
      slotKeys.push(promotedKeys);
      for (const key of promotedKeys) indexByKey.set(key, index);
      if (rawCoords) addNameIndex(rawName, index);
      continue;
    }
    const matched = [...matchedSet].sort((left, right) => left - right);
    const keep = matched[0]!;
    let merged = mergeClipListPlace(slots[keep]!, raw);
    for (const rem of matched.slice(1)) {
      merged = mergeClipListPlace(merged, slots[rem]!);
      // Remove tombstoned slot's stale keys (surviving place IDs are re-indexed
      // below via mergedKeys from merged.extra_place_ids).
      for (const oldKey of slotKeys[rem]!) {
        if (indexByKey.get(oldKey) === rem) indexByKey.delete(oldKey);
      }
      if (slotCoords[rem]) removeNameIndex(slotName[rem]!, rem);
      slots[rem] = undefined;
      slotCoords[rem] = undefined;
      slotKeys[rem] = [];
    }
    const prevKeepName = slotName[keep]!;
    const prevKeepHadCoords = slotCoords[keep] !== undefined;
    const mergedName = normalizedClipName(merged.name);
    const mergedCoords = mergedName ? parseFiniteCoordPair(merged.latitude, merged.longitude) : undefined;
    const mergedKeys = clipListPlaceIdentities(merged);

    for (const oldKey of slotKeys[keep]!) {
      if (indexByKey.get(oldKey) === keep) indexByKey.delete(oldKey);
    }
    slots[keep] = merged;
    slotName[keep] = mergedName;
    slotCoords[keep] = mergedCoords;
    slotKeys[keep] = mergedKeys;
    for (const key of mergedKeys) indexByKey.set(key, keep);
    if (prevKeepHadCoords && (prevKeepName !== mergedName || !mergedCoords)) {
      removeNameIndex(prevKeepName, keep);
    }
    if (mergedCoords) {
      addNameIndex(mergedName, keep);
    }
  }

  const compacted: Record<string, unknown>[] = [];
  for (const item of slots) {
    if (item !== undefined) compacted.push(item);
  }
  return compacted;
}

/// SL1: walk the list once, skip intra-list and account duplicates first.
/// SL2: fill remaining free slots in list order; overflow is over_cap (#293 B).
export function planClipListSave(input: {
  items: unknown[];
  existingIdentities: Iterable<string>;
  existingPlaces?: Record<string, unknown>[];
  savedPlaceCount: number | undefined;
  limit?: number;
}): ClipListSavePlan {
  // Undefined is the authoritative Pro/unknown-tier snapshot, not a free count.
  const limit = input.savedPlaceCount === undefined ? null : (input.limit ?? FREE_LIST_SAVE_LIMIT);
  const existing = new Set(input.existingIdentities);
  const rowByKey = new Map<string, Record<string, unknown>>();
  const existingByName = new Map<string, Array<{ row: Record<string, unknown>; coords: [number, number] }>>();
  for (const row of input.existingPlaces ?? []) {
    for (const key of clipListPlaceIdentities(row)) {
      if (!rowByKey.has(key)) rowByKey.set(key, row);
    }
    const name = normalizedClipName(row.name);
    const coords = name ? parseFiniteCoordPair(row.latitude, row.longitude) : undefined;
    if (name && coords) {
      const bucket = existingByName.get(name);
      if (bucket) bucket.push({ row, coords });
      else existingByName.set(name, [{ row, coords }]);
    }
  }
  const countable = input.items.filter((raw) => isPlaceObject(raw) && clipListPlaceIdentities(raw).length > 0);
  const unique = uniqueClipListItems(input.items);
  let alreadySaved = Math.max(0, countable.length - unique.length);
  const alreadyExisting: Record<string, unknown>[] = [];
  const alreadyExistingSet = new Set<Record<string, unknown>>();
  const novel: Record<string, unknown>[] = [];

  for (const raw of unique) {
    const identities = clipListPlaceIdentities(raw);
    let hasExistingKey = false;
    let matched: Record<string, unknown> | undefined;
    for (const key of identities) {
      if (existing.has(key)) hasExistingKey = true;
      if (!matched) matched = rowByKey.get(key);
    }
    let nearbyExisting: Record<string, unknown> | undefined;
    if (!hasExistingKey || !matched) {
      const name = normalizedClipName(raw.name);
      const coords = name ? parseFiniteCoordPair(raw.latitude, raw.longitude) : undefined;
      if (coords) {
        const candidates = existingByName.get(name);
        if (candidates) {
          for (const candidate of candidates) {
            if (haversineMeters(coords[0], coords[1], candidate.coords[0], candidate.coords[1]) < CLIP_LIST_NEARBY_DUPLICATE_METERS) {
              nearbyExisting = candidate.row;
              break;
            }
          }
        }
      }
    }
    if (hasExistingKey || nearbyExisting) {
      alreadySaved += 1;
      const resolvedMatch = matched ?? nearbyExisting;
      if (resolvedMatch && !alreadyExistingSet.has(resolvedMatch)) {
        alreadyExistingSet.add(resolvedMatch);
        alreadyExisting.push(resolvedMatch);
      }
      continue;
    }
    novel.push(raw);
  }

  const remainingSlots = limit === null ? novel.length
    : Math.max(0, limit - Math.max(0, input.savedPlaceCount ?? 0));
  const toInsert = novel.slice(0, remainingSlots);
  const overCapItems = novel.slice(remainingSlots);
  return {
    toInsert,
    overCapItems,
    alreadyExisting,
    newlySaved: toInsert.length,
    alreadySaved,
    overCap: overCapItems.length,
    remaining: limit === null ? null : remainingSlots - toInsert.length,
    limit,
  };
}

/// One confirmed place: insert, already saved, or cap. Fail closed.
export function clipOnePlaceQuotaDecision(
  plan: ClipListSavePlan,
): "insert" | "duplicate" | "cap" {
  if (plan.newlySaved > 0) return "insert";
  if (plan.alreadySaved > 0) return "duplicate";
  return "cap";
}

export type ClipListSavedIdentity = {
  id: string;
  provider_place_id?: string;
  name?: string;
  latitude?: number;
  longitude?: number;
  category?: string;
};

export function clipListSavedIdentity(row: Record<string, unknown>): ClipListSavedIdentity {
  const identity: ClipListSavedIdentity = { id: String(row.id ?? "") };
  if (typeof row.provider_place_id === "string" && row.provider_place_id.trim()) {
    identity.provider_place_id = row.provider_place_id;
  }
  if (typeof row.name === "string" && row.name.trim()) {
    identity.name = row.name;
  }
  const coords = parseFiniteCoordPair(row.latitude, row.longitude);
  if (coords) {
    identity.latitude = coords[0];
    identity.longitude = coords[1];
  }
  if (typeof row.category === "string" && row.category.trim()) {
    identity.category = row.category;
  }
  return identity;
}

export function clipListSaveResponse(
  plan: ClipListSavePlan,
  inserted: Record<string, unknown>[] = [],
): {
  newly_saved: number;
  already_saved: number;
  over_cap: number;
  remaining: number | null;
  limit: number | null;
  saved: ClipListSavedIdentity[];
  already: ClipListSavedIdentity[];
} {
  return {
    newly_saved: plan.newlySaved,
    already_saved: plan.alreadySaved,
    over_cap: plan.overCap,
    remaining: plan.remaining,
    limit: plan.limit,
    saved: inserted.map(clipListSavedIdentity),
    already: plan.alreadyExisting.map(clipListSavedIdentity),
  };
}

export type ParkedReviewCandidateSummary = {
  id: string;
  capture_id: string;
  name: string;
  address: string;
  status: "review";
  missing_info: string[];
};

type ReviewInboxQueryable = {
  query(sql: string, values?: unknown[]): Promise<{ rows: Array<Record<string, unknown>> }>;
};

const UUID_LIKE_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function trimmedString(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed ? trimmed : undefined;
}

function providerDisplayName(provider: string): string {
  switch (provider) {
    case "amap":
      return "Amap";
    case "baidu":
      return "Baidu Maps";
    case "apple_maps":
      return "Apple Maps";
    case "google_places":
      return "Google Maps";
    default:
      return provider;
  }
}

export function overCapPlaceToReviewCandidate(
  item: Record<string, unknown>,
  captureId: string,
): {
  capture_id: string;
  name: string;
  address: string;
  city: string;
  latitude: number | null;
  longitude: number | null;
  evidence: Array<Record<string, unknown>>;
  confidence: number;
  missing_info: string[];
  status: "review";
} {
  const promoted = promoteGooglePlaceId(item);
  const name = trimmedString(promoted.name) ?? "Saved place";
  const address = trimmedString(promoted.address) ?? "";
  const city = trimmedString(promoted.city) ?? "";
  const coords = parseFiniteCoordPair(promoted.latitude, promoted.longitude);
  const coordSystem = trimmedString(promoted.coordinate_system)?.toUpperCase();
  const provider = trimmedString(promoted.location_provider)?.toLowerCase();
  const providerPlaceId = trimmedString(promoted.provider_place_id);
  const providerMapUrl = trimmedString(promoted.provider_map_url);
  const isNonWgs = coordSystem === "GCJ-02" || coordSystem === "BD-09";

  const evidence: Array<Record<string, unknown>> = [];
  const sourceUrl = trimmedString(promoted.source_url);
  if (sourceUrl) {
    evidence.push({ text: `Source URL: ${sourceUrl}` });
  }
  const note = trimmedString(promoted.note);
  if (note) {
    evidence.push({ text: note });
  }
  const recommender = trimmedString(promoted.recommender);
  if (recommender) {
    evidence.push({ text: `Recommended by: ${recommender}` });
  }

  let hasReconstructableProviderEvidence = false;
  if (isNonWgs) {
    if (provider) {
      evidence.push({ text: `Provider: ${provider}` });
      if (providerPlaceId) {
        evidence.push({ text: `Provider place id: ${providerPlaceId}` });
        if (provider === "amap") {
          evidence.push({ text: `Amap POI id: ${providerPlaceId}` });
        } else if (provider === "baidu") {
          evidence.push({ text: `Baidu Maps POI id: ${providerPlaceId}` });
        }
      }
      if (coords) {
        evidence.push({
          text: `${providerDisplayName(provider)} reference coordinates (${coordSystem}): ${coords[0]}, ${coords[1]}`,
        });
        hasReconstructableProviderEvidence = Boolean(providerPlaceId || providerMapUrl);
      }
    } else if (coords) {
      evidence.push({
        text: `Provider reference coordinates (${coordSystem}): ${coords[0]}, ${coords[1]}`,
      });
    }
    if (providerMapUrl) {
      evidence.push({ text: `Provider map URL: ${providerMapUrl}` });
    }
  } else if (providerPlaceId) {
    evidence.push({ text: `Provider place id: ${providerPlaceId}` });
  }

  const googlePlaceId = trimmedString(promoted.google_place_id);
  if (googlePlaceId && !UUID_LIKE_PATTERN.test(googlePlaceId)) {
    evidence.push({ google_place_id: googlePlaceId, google_types: [] });
  }

  const keepCoords = coords && (!isNonWgs || !hasReconstructableProviderEvidence);
  return {
    capture_id: captureId,
    name,
    address,
    city,
    latitude: keepCoords ? coords[0] : null,
    longitude: keepCoords ? coords[1] : null,
    evidence,
    confidence: 1,
    missing_info: [UNPLACED_INBOX_MARKER],
    status: "review",
  };
}

function candidateEvidenceIds(evidence: unknown): string[] {
  if (!Array.isArray(evidence)) return [];
  const ids: string[] = [];
  for (const entry of evidence) {
    if (!entry || typeof entry !== "object") continue;
    const record = entry as Record<string, unknown>;
    const googleId = trimmedString(record.google_place_id);
    if (googleId) ids.push(`g:${googleId.toLowerCase()}`);
    const text = trimmedString(record.text);
    if (text) {
      const providerMatch = text.match(/^(?:Provider place id|Amap POI id|Baidu Maps POI id):\s*(.+)$/i);
      if (providerMatch?.[1]?.trim()) {
        ids.push(`p:${providerMatch[1].trim().toLowerCase()}`);
      }
    }
  }
  return ids;
}

function sameParkedReviewCandidate(
  existing: Record<string, unknown>,
  incoming: ReturnType<typeof overCapPlaceToReviewCandidate>,
): boolean {
  const existingIds = new Set(candidateEvidenceIds(existing.evidence));
  for (const id of candidateEvidenceIds(incoming.evidence)) {
    if (existingIds.has(id)) return true;
  }
  const existingName = normalizedClipName(existing.name);
  const incomingName = normalizedClipName(incoming.name);
  if (!existingName || existingName !== incomingName) return false;
  const existingCoords = parseFiniteCoordPair(existing.latitude, existing.longitude);
  const incomingCoords = parseFiniteCoordPair(incoming.latitude, incoming.longitude);
  if (existingCoords && incomingCoords) {
    return haversineMeters(
      existingCoords[0],
      existingCoords[1],
      incomingCoords[0],
      incomingCoords[1],
    ) < CLIP_LIST_NEARBY_DUPLICATE_METERS;
  }
  const existingAddress = normalizedClipName(existing.address);
  const incomingAddress = normalizedClipName(incoming.address);
  return Boolean(existingAddress && existingAddress === incomingAddress);
}

function toParkedReviewSummary(row: Record<string, unknown>): ParkedReviewCandidateSummary {
  const missingInfo = Array.isArray(row.missing_info)
    ? row.missing_info.filter((value): value is string => typeof value === "string")
    : [UNPLACED_INBOX_MARKER];
  return {
    id: String(row.id ?? ""),
    capture_id: String(row.capture_id ?? ""),
    name: typeof row.name === "string" ? row.name : "",
    address: typeof row.address === "string" ? row.address : "",
    status: "review",
    missing_info: missingInfo,
  };
}

/// Persist over-cap places into the caller's Review / Unplaced inbox
/// (`captures` + `place_candidates` with `status = 'review'` and
/// `missing_info = ['Unplaced inbox']`) so overflow saves are never dropped.
export async function parkOverCapPlacesInReviewInbox(
  client: ReviewInboxQueryable,
  userId: string,
  overCapItems: Record<string, unknown>[],
  options: { listId?: string; captureTitle?: string } = {},
): Promise<ParkedReviewCandidateSummary[]> {
  if (overCapItems.length === 0) return [];

  const { rows: existingParkedRows } = await client.query(
    `/* clip-list-save:existing-parked-candidates */
     select pc.id::text as id, pc.capture_id::text as capture_id, pc.name, pc.address,
            pc.latitude, pc.longitude, pc.evidence, pc.missing_info, pc.status
     from place_candidates pc
     join captures c on c.id = pc.capture_id
     where c.user_id = $1
       and pc.status = 'review'
       and $2 = any(pc.missing_info)
     order by pc.created_at desc, pc.id desc`,
    [userId, UNPLACED_INBOX_MARKER],
  );

  const existingParked: Array<Record<string, unknown>> = [...existingParkedRows];
  const parked: ParkedReviewCandidateSummary[] = [];
  let batchCaptureId: string | null = null;

  for (const item of overCapItems) {
    const previewCandidate = overCapPlaceToReviewCandidate(item, batchCaptureId ?? "");
    const existing = existingParked.find((row) => sameParkedReviewCandidate(row, previewCandidate));
    if (existing) {
      parked.push(toParkedReviewSummary(existing));
      continue;
    }

    if (!batchCaptureId) {
      const title = trimmedString(options.captureTitle) ?? "Shared list";
      const rawText = options.listId
        ? `Over-cap places parked from list ${options.listId}`
        : "Over-cap places parked in Review / Unplaced inbox";
      const { rows: captureRows } = await client.query(
        `/* clip-list-save:park-capture */
         insert into captures (user_id, source_type, title, raw_text, status)
         values ($1, 'manual', $2, $3, 'review')
         returning id::text as id`,
        [userId, title, rawText],
      );
      batchCaptureId = String(captureRows[0]?.id ?? "");
      if (!batchCaptureId) {
        throw new Error("Could not create review inbox capture for over-cap places");
      }
    }

    const candidate = overCapPlaceToReviewCandidate(item, batchCaptureId);
    const { rows: insertedRows } = await client.query(
      `/* clip-list-save:park-candidate */
       insert into place_candidates (
         capture_id, name, address, city, latitude, longitude,
         evidence, confidence, missing_info, status
       )
       values ($1, $2, $3, $4, $5, $6, $7::jsonb, $8, $9::text[], 'review')
       returning id::text as id, capture_id::text as capture_id, name, address, city,
                 latitude, longitude, evidence, confidence, missing_info, status`,
      [
        candidate.capture_id,
        candidate.name,
        candidate.address,
        candidate.city,
        candidate.latitude,
        candidate.longitude,
        JSON.stringify(candidate.evidence),
        candidate.confidence,
        candidate.missing_info,
      ],
    );
    const insertedRow = insertedRows[0];
    if (!insertedRow) {
      throw new Error("Could not persist over-cap place in review inbox");
    }
    existingParked.push(insertedRow);
    parked.push(toParkedReviewSummary(insertedRow));
  }

  return parked;
}
