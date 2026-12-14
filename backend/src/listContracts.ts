import { isGooglePlaceId } from "./clipListSave.js";
import type { JsonObject } from "./socialContracts.js";

export const listTitleMaxLength = 120;
export const listNoteMaxLength = 500;
export const listItemPayloadMaxBytes = 8 * 1024;
export const listMaxItems = 200;
/// JSON envelope (`{"places":[...]}`, commas, status/id keys) around 200 items.
export const clipListPlacesEnvelopeMaxBytes = 16 * 1024;
export const clipListPlacesBodyMaxBytes =
  listMaxItems * listItemPayloadMaxBytes + clipListPlacesEnvelopeMaxBytes;
export const listBodyMaxBytes = 16 * 1024;
export const listShareCodePattern = /^[A-Za-z0-9_-]{6,32}$/;
export const listMemberUserIdMaxLength = 128;
export const listShareBaseURL = "https://savvy.jeezlabs.io/list";
export const referralShareBaseURL = "https://savvy.jeezlabs.io/r";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export interface ListCreate {
  id?: string;
  title: string;
  note: string | null;
}

export interface ListItemCreate {
  payload: JsonObject;
  normalizedPlaceKey: string | null;
}

export interface ListJoin {
  code: string;
}

export interface ListShareCodeCreate {
  role: "editor" | "viewer";
}

export interface ListVoteInput {
  toggle: boolean;
}

export interface ListCloneInput {
  itemIds?: string[];
}

export interface ListItemVoteState {
  listId: string;
  itemId: string;
  voteCount: number;
  viewerVoted: boolean;
}

interface ListQueryResult {
  rows: JsonObject[];
  rowCount?: number | null;
}

export type ListQuery = (sql: string, values: readonly unknown[]) => Promise<ListQueryResult>;

export function normalizeListCreate(body: JsonObject): ListCreate {
  const id = optionalTrimmedString(body.id, "id");
  if (id !== undefined && !uuidPattern.test(id)) throw new Error("id must be a UUID");

  const title = optionalTrimmedString(body.title, "title");
  if (!title) throw new Error("title is required");
  if ([...title].length > listTitleMaxLength) {
    throw new Error(`title must be ${listTitleMaxLength} characters or fewer`);
  }

  const note = optionalTrimmedString(body.note, "note");
  if (note !== undefined && [...note].length > listNoteMaxLength) {
    throw new Error(`note must be ${listNoteMaxLength} characters or fewer`);
  }

  return { id, title, note: note ?? null };
}

export function normalizeListItemCreate(body: JsonObject): ListItemCreate {
  const payload = body.payload;
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    throw new Error("payload is required");
  }
  if (Buffer.byteLength(JSON.stringify(payload), "utf8") > listItemPayloadMaxBytes) {
    throw new Error("payload is too large");
  }
  const objectPayload = payload as JsonObject;
  return {
    payload: objectPayload,
    normalizedPlaceKey: deriveNormalizedPlaceKey(objectPayload),
  };
}

export function normalizeListJoin(body: JsonObject): ListJoin {
  const code = optionalTrimmedString(body.code, "code");
  if (!code) throw new Error("code is required");
  if (!listShareCodePattern.test(code)) throw new Error("code is invalid");
  return { code };
}

export function normalizeShareCodeCreate(body: JsonObject): ListShareCodeCreate {
  const role = body.role;
  if (role !== "editor" && role !== "viewer") {
    throw new Error("role must be editor or viewer");
  }
  return { role };
}

export function normalizeListVoteInput(body: JsonObject): ListVoteInput {
  if (body.toggle !== undefined && typeof body.toggle !== "boolean") {
    throw new Error("toggle must be a boolean");
  }
  return { toggle: body.toggle === true };
}

export function normalizeListCloneInput(body: JsonObject): ListCloneInput {
  const rawIds = body.item_ids ?? body.itemIds;
  if (rawIds === undefined || rawIds === null) return {};
  if (!Array.isArray(rawIds)) throw new Error("item_ids must be an array");
  if (rawIds.length === 0) throw new Error("item_ids must not be empty");
  if (rawIds.length > listMaxItems) throw new Error(`item_ids must contain ${listMaxItems} items or fewer`);
  const seen = new Set<string>();
  const itemIds: string[] = [];
  for (const raw of rawIds) {
    if (typeof raw !== "string" || !uuidPattern.test(raw.trim())) {
      throw new Error("item_ids must contain valid UUIDs");
    }
    const normalized = raw.trim().toLowerCase();
    if (!seen.has(normalized)) {
      seen.add(normalized);
      itemIds.push(normalized);
    }
  }
  return { itemIds };
}

export function normalizeListMemberUserId(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!trimmed || [...trimmed].length > listMemberUserIdMaxLength) return null;
  return trimmed;
}

export function normalizeListShareCode(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return listShareCodePattern.test(trimmed) ? trimmed : null;
}

export function normalizeListItemId(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return uuidPattern.test(trimmed) ? trimmed.toLowerCase() : null;
}

function normalizedVenueText(value: unknown): string {
  if (typeof value !== "string") return "";
  return value
    .normalize("NFKD")
    .toLowerCase()
    .replace(/ß/g, "ss")
    .replace(/ς/g, "σ")
    .replace(/\p{M}/gu, (mark) => ((mark.codePointAt(0) ?? 0) <= 0x050f ? "" : mark))
    .replace(/[^\p{L}\p{M}\p{N}]+/gu, " ")
    .trim();
}

function finiteNumber(value: unknown): number | undefined {
  if (typeof value === "number") return Number.isFinite(value) ? value : undefined;
  if (typeof value === "string" && value.trim()) {
    const parsed = Number(value.trim());
    return Number.isFinite(parsed) ? parsed : undefined;
  }
  return undefined;
}

function roundedCoord(value: number, isLongitude = false): string {
  let rounded = Math.round(value * 1_000) / 1_000;
  if (Object.is(rounded, -0)) rounded = 0;
  if (isLongitude && rounded === -180) rounded = 180;
  return rounded.toFixed(3);
}

function safeIdentifierToken(value: string | null): string | null {
  if (!value || value.length > 256 || /[\u0000-\u001f\u007f\s]/.test(value)) return null;
  return value;
}

function firstNonEmptyString(values: readonly unknown[]): string | null {
  for (const value of values) {
    if (typeof value === "string" && value.trim()) return value.trim();
  }
  return null;
}

/// Deterministic cross-member overlap key for a collaborative list item payload.
/// Precedence:
/// 1. Explicit `google_place_id` / `googlePlaceId` (or Google ID in `sourceID` / `extraPlaceIds`)
/// 2. Explicit `(location_provider, provider_place_id)`
/// 3. Normalized venue name (`name` / `title`) + 3-decimal rounded `(lat, lng)` (~111m grid)
/// 4. Normalized venue name + normalized address (`address` / `subtitle`)
export function deriveNormalizedPlaceKey(payload: unknown): string | null {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null;
  const record = payload as Record<string, unknown>;

  const explicitGoogleId = safeIdentifierToken(firstNonEmptyString([
    record.google_place_id,
    record.googlePlaceId,
    record.googlePlaceID,
  ]));
  if (explicitGoogleId && !uuidPattern.test(explicitGoogleId)) {
    return `gpid:${explicitGoogleId.toLowerCase()}`;
  }

  const candidateIds: string[] = [];
  const sourceId = firstNonEmptyString([record.sourceID, record.source_id]);
  if (sourceId) candidateIds.push(sourceId);
  const extras = Array.isArray(record.extraPlaceIds)
    ? record.extraPlaceIds
    : Array.isArray(record.extra_place_ids)
      ? record.extra_place_ids
      : [];
  for (const extra of extras) {
    if (typeof extra === "string" && extra.trim()) candidateIds.push(extra.trim());
  }
  const promotedGoogleId = candidateIds.find((id) => isGooglePlaceId(id));
  if (promotedGoogleId) {
    return `gpid:${promotedGoogleId.toLowerCase()}`;
  }

  const provider = safeIdentifierToken(firstNonEmptyString([record.location_provider, record.locationProvider]));
  const providerPlaceId = safeIdentifierToken(firstNonEmptyString([
    record.provider_place_id,
    record.providerPlaceId,
    record.providerPlaceID,
  ]));
  if (provider && providerPlaceId) {
    return `prov:${provider.toLowerCase()}:${providerPlaceId.toLowerCase()}`;
  }

  const name = normalizedVenueText(record.name ?? record.title);
  if (!name) return null;

  const lat = finiteNumber(record.latitude ?? record.lat);
  const lng = finiteNumber(record.longitude ?? record.lng ?? record.lon);
  if (
    lat !== undefined
    && lng !== undefined
    && Math.abs(lat) <= 90
    && Math.abs(lng) <= 180
    && !(lat === 0 && lng === 0)
  ) {
    return `loc:${name}|${roundedCoord(lat)}|${roundedCoord(lng, true)}`;
  }

  const address = normalizedVenueText(record.address ?? record.subtitle);
  if (address) {
    return `addr:${name}|${address}`;
  }

  return null;
}

export function canDeleteListItem(input: {
  viewerRole: string | null;
  viewerUserId: string;
  itemAddedBy: string | null;
}): boolean {
  if (!input.viewerRole) return false;
  if (input.viewerRole === "owner") return true;
  return Boolean(input.itemAddedBy && input.itemAddedBy === input.viewerUserId);
}

const memberListSelect = `select
  l.id::text as id,
  l.owner_id,
  l.title,
  l.note,
  l.created_at,
  l.updated_at,
  m.role as viewer_role,
  coalesce(
    (
      select json_agg(json_build_object(
        'id', li.id::text,
        'payload', li.payload,
        'added_by', li.added_by,
        'normalized_place_key', li.normalized_place_key,
        'vote_count', coalesce(v.vote_count, 0),
        'viewer_voted', coalesce(v.viewer_voted, false),
        'created_at', li.created_at
      ) order by li.created_at, li.id)
      from list_items li
      left join (
        select
          list_item_id,
          count(*)::int as vote_count,
          bool_or(user_id = $1) as viewer_voted
        from list_item_votes
        where list_id = l.id
        group by list_item_id
      ) v on v.list_item_id = li.id
      where li.list_id = l.id
    ),
    '[]'::json
  ) as items
from lists l
join list_members m on m.list_id = l.id and m.user_id = $1`;

export async function listsForMember(userId: string, query: ListQuery): Promise<JsonObject[]> {
  if (!userId.trim()) throw new Error("Authenticated user id is required");
  const { rows } = await query(
    `${memberListSelect}
order by l.created_at desc`,
    [userId],
  );
  return rows;
}

export async function listForMember(
  listId: string,
  userId: string,
  query: ListQuery,
): Promise<JsonObject | null> {
  if (!userId.trim()) throw new Error("Authenticated user id is required");
  if (!uuidPattern.test(listId)) return null;
  const { rows } = await query(
    `${memberListSelect}
where l.id = $2
limit 1`,
    [userId, listId],
  );
  return rows[0] ?? null;
}

export async function memberRole(
  listId: string,
  userId: string,
  query: ListQuery,
): Promise<string | null> {
  if (!userId.trim()) throw new Error("Authenticated user id is required");
  if (!uuidPattern.test(listId)) return null;
  const { rows } = await query(
    `select role
from list_members
where list_id = $1 and user_id = $2
limit 1`,
    [listId, userId],
  );
  const role = rows[0]?.role;
  return typeof role === "string" && role ? role : null;
}

export async function listMembersForViewer(
  listId: string,
  viewerId: string,
  query: ListQuery,
): Promise<JsonObject[]> {
  if (!viewerId.trim()) throw new Error("Authenticated user id is required");
  if (!uuidPattern.test(listId)) return [];
  const { rows } = await query(
    `select
  m.user_id,
  m.role,
  p.display_name,
  m.created_at
from list_members m
join profiles p on p.id = m.user_id
where m.list_id = $1
  and exists (
    select 1
    from list_members viewer
    where viewer.list_id = m.list_id and viewer.user_id = $2
  )
order by m.created_at, m.user_id`,
    [listId, viewerId],
  );
  return rows;
}

export async function shareCodesForOwner(
  listId: string,
  ownerId: string,
  query: ListQuery,
): Promise<JsonObject[]> {
  if (!ownerId.trim()) throw new Error("Authenticated user id is required");
  if (!uuidPattern.test(listId)) return [];
  const { rows } = await query(
    `select
  c.code,
  c.role,
  c.expires_at,
  c.created_at
from list_share_codes c
where c.list_id = $1
  and exists (
    select 1
    from list_members owner
    where owner.list_id = c.list_id and owner.user_id = $2 and owner.role = 'owner'
  )
order by c.created_at desc, c.code`,
    [listId, ownerId],
  );
  return rows;
}

export async function listItemVoteSummary(
  listId: string,
  itemId: string,
  viewerId: string,
  query: ListQuery,
): Promise<ListItemVoteState> {
  const { rows } = await query(
    `select
       count(*)::int as vote_count,
       coalesce(bool_or(user_id = $3), false) as viewer_voted
     from list_item_votes
     where list_id = $1 and list_item_id = $2`,
    [listId, itemId, viewerId],
  );
  const row = rows[0] ?? {};
  return {
    listId,
    itemId,
    voteCount: nonNegativeInt(row.vote_count),
    viewerVoted: row.viewer_voted === true,
  };
}

/// Resolve the read-only preview behind a bearer-style list share code. The
/// code itself is the authorization boundary: no member, profile, or owner
/// identifiers are returned in the App Clip response. Only aggregate overlap
/// and vote counts are projected.
export async function publicListForShareCode(
  code: string,
  query: ListQuery,
): Promise<JsonObject | null> {
  const normalizedCode = normalizeListShareCode(code);
  if (!normalizedCode) return null;
  const { rows } = await query(
    `select
  l.id::text as id,
  l.title,
  l.note,
  l.created_at,
  l.updated_at,
  c.role as viewer_role,
  c.expires_at,
  coalesce(
    (
      select json_agg(json_build_object(
        'id', li.id::text,
        'payload', li.payload,
        'normalized_place_key', li.normalized_place_key,
        'saver_slot', li.saver_slot,
        'overlap_count', coalesce(o.overlap_count, 0),
        'vote_count', coalesce(v.vote_count, 0),
        'created_at', li.created_at
      ) order by li.created_at, li.id)
      from (
        select
          id,
          payload,
          normalized_place_key,
          created_at,
          case
            when added_by is not null then dense_rank() over (order by added_by)
            else null
          end as saver_slot
        from list_items
        where list_id = l.id
      ) li
      left join (
        select
          normalized_place_key,
          count(distinct added_by)::int as overlap_count
        from list_items
        where list_id = l.id and normalized_place_key is not null
        group by normalized_place_key
      ) o on o.normalized_place_key = li.normalized_place_key
      left join (
        select
          list_item_id,
          count(*)::int as vote_count
        from list_item_votes
        where list_id = l.id
        group by list_item_id
      ) v on v.list_item_id = li.id
    ),
    '[]'::json
  ) as items
from list_share_codes c
join lists l on l.id = c.list_id
where c.code = $1
limit 1`,
    [normalizedCode],
  );
  return rows[0] ?? null;
}

export function formatPublicListPreview(row: JsonObject): JsonObject {
  const role = row.viewer_role === "editor" ? "editor" : "viewer";
  const rawItems = (Array.isArray(row.items) ? row.items : [])
    .filter((item): item is JsonObject => Boolean(item) && typeof item === "object" && !Array.isArray(item));

  const parsedItems: Array<{
    item: JsonObject;
    payload: JsonObject;
    normalizedPlaceKey: string | null;
    saverSlot: number | null;
    addedBy: string | null;
  }> = [];
  const slotSaversByKey = new Map<string, Set<number>>();
  const fallbackAddedByKey = new Map<string, Set<string>>();

  for (const item of rawItems) {
    const payload = item.payload;
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) continue;
    const normalizedPlaceKey = stringOrNull(item.normalized_place_key)
      ?? deriveNormalizedPlaceKey(payload);
    const rawSlot = item.saver_slot ?? item.saverSlot;
    const saverSlot = typeof rawSlot === "number" && Number.isInteger(rawSlot) && rawSlot > 0
      ? rawSlot
      : typeof rawSlot === "string" && /^\d+$/.test(rawSlot.trim()) && Number(rawSlot.trim()) > 0
        ? Number(rawSlot.trim())
        : null;
    const addedBy = stringOrNull(item.added_by ?? item.addedBy);

    if (normalizedPlaceKey) {
      if (saverSlot !== null) {
        let slots = slotSaversByKey.get(normalizedPlaceKey);
        if (!slots) {
          slots = new Set<number>();
          slotSaversByKey.set(normalizedPlaceKey, slots);
        }
        slots.add(saverSlot);
      } else if (addedBy) {
        let savers = fallbackAddedByKey.get(normalizedPlaceKey);
        if (!savers) {
          savers = new Set<string>();
          fallbackAddedByKey.set(normalizedPlaceKey, savers);
        }
        savers.add(addedBy);
      }
    }

    parsedItems.push({
      item,
      payload: payload as JsonObject,
      normalizedPlaceKey,
      saverSlot,
      addedBy,
    });
  }

  const items: JsonObject[] = [];
  for (const { item, payload, normalizedPlaceKey } of parsedItems) {
    const sqlOverlapCount = nonNegativeInt(item.overlap_count ?? item.overlapCount);
    const slotCount = normalizedPlaceKey ? (slotSaversByKey.get(normalizedPlaceKey)?.size ?? 0) : 0;
    const addedByCount = normalizedPlaceKey ? (fallbackAddedByKey.get(normalizedPlaceKey)?.size ?? 0) : 0;
    const derivedOverlapCount = slotCount > 0 ? slotCount : (addedByCount >= 2 ? addedByCount : 0);
    const overlapCount = Math.max(sqlOverlapCount, derivedOverlapCount);
    const voteCount = nonNegativeInt(item.vote_count ?? item.voteCount);
    items.push({
      ...payload,
      normalizedPlaceKey,
      overlapCount,
      coSaverUserIds: [],
      isOverlapping: overlapCount >= 2,
      voteCount,
      viewerVoted: false,
    });
  }

  return {
    list: {
      id: stringOrNull(row.id),
      title: stringOrNull(row.title),
      note: stringOrNull(row.note),
      ownerDisplayName: "Shared list",
      viewerRole: role,
      items,
      createdAt: isoTimestamp(row.created_at),
      updatedAt: isoTimestamp(row.updated_at),
    },
    role,
  };
}

/// O(N) overlap and vote enrichment across all items of a list.
/// Distinct non-null `added_by` user IDs determine `overlapCount`, so one
/// member saving the same shop multiple times never inflates `overlapCount`.
export function enrichListItemRows(rawItems: readonly JsonObject[]): JsonObject[] {
  const coSaversByKey = new Map<string, Set<string>>();
  const keys: Array<string | null> = new Array(rawItems.length);

  for (let i = 0; i < rawItems.length; i += 1) {
    const item = rawItems[i];
    const key = stringOrNull(item.normalized_place_key)
      ?? stringOrNull(item.normalizedPlaceKey)
      ?? deriveNormalizedPlaceKey(item.payload);
    keys[i] = key;
    const addedBy = stringOrNull(item.added_by);
    if (key && addedBy) {
      let bucket = coSaversByKey.get(key);
      if (!bucket) {
        bucket = new Set<string>();
        coSaversByKey.set(key, bucket);
      }
      bucket.add(addedBy);
    }
  }

  const sortedCoSaversByKey = new Map<string, string[]>();
  for (const [key, set] of coSaversByKey) {
    sortedCoSaversByKey.set(key, [...set].sort());
  }

  const enriched: JsonObject[] = new Array(rawItems.length);
  for (let i = 0; i < rawItems.length; i += 1) {
    const item = rawItems[i];
    const key = keys[i];
    const addedBy = stringOrNull(item.added_by);
    const coSaverUserIds = key
      ? (sortedCoSaversByKey.get(key)?.slice() ?? [])
      : addedBy
        ? [addedBy]
        : [];
    const overlapCount = coSaverUserIds.length;
    const voteCount = nonNegativeInt(item.vote_count ?? item.voteCount);
    const viewerVoted = (item.viewer_voted ?? item.viewerVoted) === true;
    enriched[i] = formatListItemRow(item, {
      normalizedPlaceKey: key,
      overlapCount,
      coSaverUserIds,
      isOverlapping: overlapCount >= 2,
      voteCount,
      viewerVoted,
    });
  }
  return enriched;
}

export function formatListRow(row: JsonObject): JsonObject {
  const rawItems = (Array.isArray(row.items) ? row.items : [])
    .filter((item): item is JsonObject => Boolean(item) && typeof item === "object" && !Array.isArray(item));
  return {
    id: stringOrNull(row.id),
    title: stringOrNull(row.title),
    note: stringOrNull(row.note),
    owner_id: stringOrNull(row.owner_id),
    viewer_role: stringOrNull(row.viewer_role),
    items: enrichListItemRows(rawItems),
    created_at: isoTimestamp(row.created_at),
    updated_at: isoTimestamp(row.updated_at),
  };
}

export function formatListItemRow(
  row: JsonObject,
  enrichment?: {
    normalizedPlaceKey: string | null;
    overlapCount: number;
    coSaverUserIds: string[];
    isOverlapping: boolean;
    voteCount: number;
    viewerVoted: boolean;
  },
): JsonObject {
  const addedBy = stringOrNull(row.added_by);
  const normalizedPlaceKey = enrichment
    ? enrichment.normalizedPlaceKey
    : (stringOrNull(row.normalized_place_key)
      ?? stringOrNull(row.normalizedPlaceKey)
      ?? deriveNormalizedPlaceKey(row.payload));
  const coSaverUserIds = enrichment
    ? enrichment.coSaverUserIds
    : Array.isArray(row.coSaverUserIds)
      ? row.coSaverUserIds.filter((v): v is string => typeof v === "string" && v.length > 0)
      : addedBy
        ? [addedBy]
        : [];
  const overlapCount = enrichment
    ? enrichment.overlapCount
    : row.overlap_count !== undefined || row.overlapCount !== undefined
      ? nonNegativeInt(row.overlap_count ?? row.overlapCount)
      : coSaverUserIds.length;
  const voteCount = enrichment
    ? enrichment.voteCount
    : nonNegativeInt(row.vote_count ?? row.voteCount);
  const viewerVoted = enrichment
    ? enrichment.viewerVoted
    : (row.viewer_voted ?? row.viewerVoted) === true;

  return {
    id: stringOrNull(row.id),
    payload: row.payload ?? null,
    added_by: addedBy,
    created_at: isoTimestamp(row.created_at),
    normalizedPlaceKey,
    overlapCount,
    coSaverUserIds,
    isOverlapping: enrichment ? enrichment.isOverlapping : overlapCount >= 2,
    voteCount,
    viewerVoted,
  };
}

function isValidAmapProviderMapUrl(value: string | null): boolean {
  if (!value || value.length > 1_000) return false;
  try {
    const parsed = new URL(value);
    return parsed.protocol === "https:" && parsed.hostname === "uri.amap.com";
  } catch {
    return false;
  }
}

function reconstructAmapProviderPlaceId(
  record: Record<string, unknown>,
  providerMapUrl: string | null,
  latitude: number,
  longitude: number,
): string | null {
  if (!isValidAmapProviderMapUrl(providerMapUrl)) return null;
  try {
    const parsed = new URL(providerMapUrl!);
    const urlPoiId = safeIdentifierToken(firstNonEmptyString([
      parsed.searchParams.get("poiid"),
      parsed.searchParams.get("id"),
    ]));
    if (urlPoiId && urlPoiId.length <= 255) return urlPoiId;
  } catch {
    // Already validated above.
  }

  const sourceId = safeIdentifierToken(firstNonEmptyString([record.sourceID, record.source_id]));
  if (sourceId) {
    if (!uuidPattern.test(sourceId) && !isGooglePlaceId(sourceId) && sourceId.length <= 255) {
      return sourceId;
    }
    const prefixed = `amap-list:${sourceId.toLowerCase()}`;
    if (prefixed.length <= 255) return prefixed;
  }

  const itemId = safeIdentifierToken(firstNonEmptyString([record.id]));
  if (itemId) {
    const prefixed = `amap-list:${itemId.toLowerCase()}`;
    if (prefixed.length <= 255) return prefixed;
  }

  return `amap-loc:${roundedCoord(latitude)},${roundedCoord(longitude, true)}`;
}

/// Convert a collaborative list item payload (either Swift `SaveListItem`
/// camelCase shape or snake_case place shape) into a `places` insert payload
/// compatible with `planClipListSave` and `saveClipListPlaces`.
export function listItemPayloadToPlaceCandidate(
  payload: unknown,
  options?: { sourceProviderPlaceId?: string | null; sourceProviderMapUrl?: string | null },
): JsonObject | null {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null;
  const record = payload as Record<string, unknown>;
  const name = firstNonEmptyString([record.name, record.title]);
  if (!name) return null;

  const address = firstNonEmptyString([record.address, record.subtitle]) ?? "";
  const latitude = finiteNumber(record.latitude ?? record.lat) ?? 0;
  const longitude = finiteNumber(record.longitude ?? record.lng ?? record.lon) ?? 0;
  const explicitGoogleId = firstNonEmptyString([
    record.google_place_id,
    record.googlePlaceId,
    record.googlePlaceID,
  ]);
  const sourceId = firstNonEmptyString([record.sourceID, record.source_id]);
  const extraPlaceIds = Array.isArray(record.extra_place_ids)
    ? record.extra_place_ids.filter((v): v is string => typeof v === "string" && v.trim() !== "")
    : Array.isArray(record.extraPlaceIds)
      ? record.extraPlaceIds.filter((v): v is string => typeof v === "string" && v.trim() !== "")
      : [];
  const googlePlaceId = (explicitGoogleId && !uuidPattern.test(explicitGoogleId) ? explicitGoogleId : null)
    ?? [sourceId, ...extraPlaceIds].find((v): v is string => Boolean(v && isGooglePlaceId(v)))
    ?? null;

  const photoUrls = Array.isArray(record.business_photo_urls)
    ? record.business_photo_urls.filter((v): v is string => typeof v === "string" && v.trim() !== "")
    : Array.isArray(record.photoURLs)
      ? record.photoURLs.filter((v): v is string => typeof v === "string" && v.trim() !== "")
      : [];

  const place: JsonObject = {
    name,
    address,
    latitude,
    longitude,
    category: firstNonEmptyString([record.category]) ?? "food",
    status: "want_to_go",
  };
  if (googlePlaceId) place.google_place_id = googlePlaceId;
  if (extraPlaceIds.length > 0) place.extra_place_ids = extraPlaceIds;

  const note = firstNonEmptyString([record.note]);
  if (note) place.note = note;
  const sourceUrl = firstNonEmptyString([record.source_url, record.sourceURL]);
  if (sourceUrl) place.source_url = sourceUrl;
  const recommender = firstNonEmptyString([record.recommender, record.addedByDisplayName]);
  if (recommender) place.recommender = recommender;
  const coordinateSystem = firstNonEmptyString([record.coordinate_system, record.coordinateSystem]);
  if (coordinateSystem) place.coordinate_system = coordinateSystem;
  const locationProvider = firstNonEmptyString([record.location_provider, record.locationProvider]);
  if (locationProvider) place.location_provider = locationProvider;
  const providerMapUrl = firstNonEmptyString([
    record.provider_map_url,
    record.providerMapUrl,
    options?.sourceProviderMapUrl,
  ]);
  if (providerMapUrl) place.provider_map_url = providerMapUrl;
  let providerPlaceId = firstNonEmptyString([
    record.provider_place_id,
    record.providerPlaceId,
    record.providerPlaceID,
    options?.sourceProviderPlaceId,
  ]);
  if (!providerPlaceId && coordinateSystem === "GCJ-02" && locationProvider === "amap") {
    providerPlaceId = reconstructAmapProviderPlaceId(record, providerMapUrl, latitude, longitude);
  }
  if (providerPlaceId) place.provider_place_id = providerPlaceId;
  const googleRating = finiteNumber(record.google_rating ?? record.rating);
  if (googleRating !== undefined) place.google_rating = googleRating;
  if (photoUrls.length > 0) {
    place.source_image_url = photoUrls[0];
    place.business_photo_urls = photoUrls;
  }
  return place;
}

export function formatListMemberRow(row: JsonObject): JsonObject {
  return {
    user_id: stringOrNull(row.user_id),
    role: stringOrNull(row.role),
    display_name: stringOrNull(row.display_name),
    created_at: isoTimestamp(row.created_at),
  };
}

export function formatShareCodeRow(row: JsonObject, shareBaseURL = listShareBaseURL): JsonObject {
  const code = stringOrNull(row.code);
  return {
    code,
    role: stringOrNull(row.role),
    url: code ? listShareURL(code, shareBaseURL) : null,
    expires_at: isoTimestamp(row.expires_at),
    created_at: isoTimestamp(row.created_at),
  };
}

export function listShareURL(code: string, shareBaseURL = listShareBaseURL): string {
  return `${shareBaseURL.replace(/\/+$/, "")}?c=${code}`;
}

export function referralShareURL(code: string, shareBaseURL = referralShareBaseURL): string {
  return `${shareBaseURL.replace(/\/+$/, "")}/${code}`;
}

function optionalTrimmedString(value: unknown, field: string): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") throw new Error(`${field} must be a string`);
  const trimmed = value.trim();
  return trimmed ? trimmed : undefined;
}

function stringOrNull(value: unknown): string | null {
  return typeof value === "string" && value ? value : null;
}

function nonNegativeInt(value: unknown): number {
  if (typeof value === "number" && Number.isFinite(value)) return Math.max(0, Math.trunc(value));
  if (typeof value === "string" && value.trim()) {
    const parsed = Number(value.trim());
    if (Number.isFinite(parsed)) return Math.max(0, Math.trunc(parsed));
  }
  return 0;
}

function isoTimestamp(value: unknown): string | null {
  const date = value instanceof Date ? value : typeof value === "string" ? new Date(value) : null;
  if (!date || Number.isNaN(date.getTime())) return null;
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}
