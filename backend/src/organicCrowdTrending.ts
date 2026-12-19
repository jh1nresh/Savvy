import { createHash } from "node:crypto";
import type pg from "pg";
import type {
  BoundingBox,
  CanonicalPlaceCategory,
  CanonicalPlaceWithSocialLinks,
  RegionJurisdiction,
} from "./canonicalSocialPlaces.js";
import { gcj02ToWgs84, wgs84ToGcj02 } from "./publicDiscovery.js";
import { normalizeCityIdentity } from "./trendingCityDemand.js";

export const HARD_MIN_K_ANONYMITY_SAVERS = 3;
export const DEFAULT_K_ANONYMITY_MIN_SAVERS = 3;
export const ORGANIC_TRENDING_HALF_LIFE_DAYS = 14;
export const ORGANIC_TRENDING_WINDOW_DAYS = 14;
export const ORGANIC_PACK_VERSION = "organic_crowd_14d";

const VALID_CANONICAL_CATEGORIES = new Set<CanonicalPlaceCategory>([
  "restaurant",
  "cafe",
  "dessert",
  "bar",
  "night_market",
  "attraction",
  "hotel",
  "shopping",
  "street_walk",
  "other",
]);

const ALLOWED_PLATFORMS = new Set([
  "threads",
  "instagram",
  "youtube",
  "xiaohongshu",
  "douyin",
  "tiktok",
  "reddit",
  "x",
  "blog",
  "other",
]);

export function mapPlaceCategoryToCanonical(raw: string | null | undefined): CanonicalPlaceCategory {
  const norm = (raw ?? "").trim().toLowerCase();
  if (VALID_CANONICAL_CATEGORIES.has(norm as CanonicalPlaceCategory)) {
    return norm as CanonicalPlaceCategory;
  }
  switch (norm) {
    case "food":
      return "restaurant";
    case "stay":
      return "hotel";
    case "sight":
      return "attraction";
    default:
      return "other";
  }
}

export function normalizeOrganicVenueKey(input: {
  savvyPlaceId?: string | null;
  googlePlaceId?: string | null;
  amapId?: string | null;
}): string | null {
  const savvy = input.savvyPlaceId?.trim();
  if (savvy && /^svp_[a-z0-9]+(?:_[a-z0-9]+)+$/.test(savvy)) {
    return savvy;
  }
  const google = input.googlePlaceId?.trim();
  if (google && /^[A-Za-z0-9_-]{3,120}$/.test(google)) {
    return `gp_${google}`;
  }
  const amap = input.amapId?.trim();
  if (amap && /^[A-Za-z0-9_-]{3,120}$/.test(amap)) {
    return `amap_${amap}`;
  }
  return null;
}

export interface RawOrganicPlaceSignalRow {
  userId: string;
  savvyPlaceId?: string | null;
  googlePlaceId?: string | null;
  amapId?: string | null;
  placeName: string;
  category?: string | null;
  rawCity?: string | null;
  address?: string | null;
  latitude: number;
  longitude: number;
  coordinateSystem?: string | null;
  sourcePlatform?: string | null;
  savedAt: Date;
  firstVisitedAt?: Date | null;
}

function bd09ToGcj02(bdLat: number, bdLng: number): { latitude: number; longitude: number } {
  const xPi = (Math.PI * 3000.0) / 180.0;
  const x = bdLng - 0.0065;
  const y = bdLat - 0.006;
  const z = Math.sqrt(x * x + y * y) - 0.00002 * Math.sin(y * xPi);
  const theta = Math.atan2(y, x) - 0.000003 * Math.cos(x * xPi);
  return {
    latitude: z * Math.sin(theta),
    longitude: z * Math.cos(theta),
  };
}

export function normalizeSignalCoordinateToWgs84(
  latitude: number,
  longitude: number,
  coordinateSystem?: string | null,
): { latitude: number; longitude: number } {
  const norm = (coordinateSystem ?? "WGS84").trim().toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (norm === "GCJ02") {
    return gcj02ToWgs84(latitude, longitude);
  }
  if (norm === "BD09") {
    const gcj = bd09ToGcj02(latitude, longitude);
    return gcj02ToWgs84(gcj.latitude, gcj.longitude);
  }
  return { latitude, longitude };
}

export interface OrganicCrowdTrendingRow {
  venueKey: string;
  savvyPlaceId: string | null;
  googlePlaceId: string | null;
  amapId: string | null;
  canonicalName: string;
  category: CanonicalPlaceCategory;
  citySlug: string;
  address: string | null;
  jurisdiction: RegionJurisdiction;
  wgs84Lat: number;
  wgs84Lng: number;
  distinctSavers14d: number;
  distinctVisitors14d: number;
  platformBreakdown: Record<string, number>;
  decayedSaveScore: number;
  latestSavedAt: Date;
}

function isValidWgs84(lat: number, lng: number): boolean {
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return false;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return false;
  // Reject null-island (0, 0) ungrounded placeholders.
  if (Math.abs(lat) < 0.0001 && Math.abs(lng) < 0.0001) return false;
  return true;
}

function pickModeString(counts: Map<string, number>): string | null {
  let bestVal: string | null = null;
  let bestCount = -1;
  for (const [val, count] of counts.entries()) {
    if (count > bestCount || (count === bestCount && bestVal !== null && val < bestVal)) {
      bestVal = val;
      bestCount = count;
    }
  }
  return bestVal;
}

/**
 * Pure, deterministic Layer 1 organic crowd aggregation engine.
 * - Deduplicates per `(venueKey, userId)` so one user cannot spam a venue's count.
 * - Enforces hard k-anonymity (`minSavers >= 3`) before emitting any venue.
 * - Computes 14-day exponential decay score aligned with iOS LiveMapTrendingSpotlightEngine.
 * - Strips all PII (`userId`, notes, private links) from emitted records.
 */
export function aggregateOrganicCrowdSignals(
  rows: readonly RawOrganicPlaceSignalRow[],
  options: {
    now?: Date;
    minSavers?: number;
    windowDays?: number;
    halfLifeDays?: number;
  } = {},
): OrganicCrowdTrendingRow[] {
  const now = options.now ?? new Date();
  const minSavers = Math.max(
    HARD_MIN_K_ANONYMITY_SAVERS,
    Math.floor(options.minSavers ?? DEFAULT_K_ANONYMITY_MIN_SAVERS),
  );
  const windowMs = (options.windowDays ?? ORGANIC_TRENDING_WINDOW_DAYS) * 86_400_000;
  const halfLifeDays = Math.max(1, options.halfLifeDays ?? ORGANIC_TRENDING_HALF_LIFE_DAYS);
  const cutoffMs = now.getTime() - windowMs;
  const ln2 = Math.LN2;

  interface UserVenueSignal {
    savedAt: Date;
    visited: boolean;
    platform: string;
  }

  interface VenueAccumulator {
    venueKey: string;
    savvyPlaceId: string | null;
    googlePlaceId: string | null;
    amapId: string | null;
    users: Map<string, UserVenueSignal>;
    nameCounts: Map<string, number>;
    categoryCounts: Map<CanonicalPlaceCategory, number>;
    cityCounts: Map<string, number>;
    cityJurisdiction: Map<string, RegionJurisdiction>;
    addressCounts: Map<string, number>;
    lats: number[];
    lngs: number[];
    latestSavedAt: Date;
  }

  const venues = new Map<string, VenueAccumulator>();

  for (const row of rows) {
    const userId = row.userId?.trim();
    if (!userId) continue;
    const savedAtMs = row.savedAt.getTime();
    if (!Number.isFinite(savedAtMs) || savedAtMs < cutoffMs || savedAtMs > now.getTime() + 86_400_000) {
      continue;
    }
    if (!isValidWgs84(row.latitude, row.longitude)) continue;
    const normalizedCoord = normalizeSignalCoordinateToWgs84(
      row.latitude,
      row.longitude,
      row.coordinateSystem,
    );
    if (!isValidWgs84(normalizedCoord.latitude, normalizedCoord.longitude)) continue;

    const venueKey = normalizeOrganicVenueKey({
      savvyPlaceId: row.savvyPlaceId,
      googlePlaceId: row.googlePlaceId,
      amapId: row.amapId,
    });
    if (!venueKey) continue;

    const cityIdentity = normalizeCityIdentity(row.rawCity);
    if (!cityIdentity) continue;

    const trimmedName = row.placeName?.trim();
    if (!trimmedName) continue;

    const rawPlatform = (row.sourcePlatform ?? "other").trim().toLowerCase();
    const platform = ALLOWED_PLATFORMS.has(rawPlatform) ? rawPlatform : "other";
    const visited = Boolean(row.firstVisitedAt && Number.isFinite(row.firstVisitedAt.getTime()));

    let acc = venues.get(venueKey);
    if (!acc) {
      acc = {
        venueKey,
        savvyPlaceId: row.savvyPlaceId?.trim() || null,
        googlePlaceId: row.googlePlaceId?.trim() || null,
        amapId: row.amapId?.trim() || null,
        users: new Map(),
        nameCounts: new Map(),
        categoryCounts: new Map(),
        cityCounts: new Map(),
        cityJurisdiction: new Map(),
        addressCounts: new Map(),
        lats: [],
        lngs: [],
        latestSavedAt: row.savedAt,
      };
      venues.set(venueKey, acc);
    } else {
      if (!acc.savvyPlaceId && row.savvyPlaceId?.trim()) acc.savvyPlaceId = row.savvyPlaceId.trim();
      if (!acc.googlePlaceId && row.googlePlaceId?.trim()) acc.googlePlaceId = row.googlePlaceId.trim();
      if (!acc.amapId && row.amapId?.trim()) acc.amapId = row.amapId.trim();
      if (row.savedAt > acc.latestSavedAt) acc.latestSavedAt = row.savedAt;
    }

    // Deduplicate per distinct user: keep most recent save + visited flag for this user.
    const existingUser = acc.users.get(userId);
    if (!existingUser) {
      acc.users.set(userId, { savedAt: row.savedAt, visited, platform });
      acc.nameCounts.set(trimmedName, (acc.nameCounts.get(trimmedName) ?? 0) + 1);
      const cat = mapPlaceCategoryToCanonical(row.category);
      acc.categoryCounts.set(cat, (acc.categoryCounts.get(cat) ?? 0) + 1);
      acc.cityCounts.set(cityIdentity.slug, (acc.cityCounts.get(cityIdentity.slug) ?? 0) + 1);
      acc.cityJurisdiction.set(cityIdentity.slug, cityIdentity.jurisdiction);
      const addr = row.address?.trim();
      if (addr) {
        acc.addressCounts.set(addr, (acc.addressCounts.get(addr) ?? 0) + 1);
      }
      acc.lats.push(normalizedCoord.latitude);
      acc.lngs.push(normalizedCoord.longitude);
    } else {
      if (row.savedAt > existingUser.savedAt) {
        existingUser.savedAt = row.savedAt;
        if (platform !== "other") existingUser.platform = platform;
      }
      if (visited) existingUser.visited = true;
    }
  }

  const results: OrganicCrowdTrendingRow[] = [];

  for (const acc of venues.values()) {
    const distinctSavers14d = acc.users.size;
    if (distinctSavers14d < minSavers) continue;

    let distinctVisitors14d = 0;
    let rawDecaySum = 0;
    const platformBreakdown: Record<string, number> = {};
    const socialPlatforms = new Set<string>();

    for (const signal of acc.users.values()) {
      if (signal.visited) distinctVisitors14d += 1;
      const ageDays = Math.max(0, (now.getTime() - signal.savedAt.getTime()) / 86_400_000);
      const decay = Math.exp((-ln2 * ageDays) / halfLifeDays);
      const visitBonus = signal.visited ? 1.25 : 1.0;
      rawDecaySum += decay * visitBonus;
      platformBreakdown[signal.platform] = (platformBreakdown[signal.platform] ?? 0) + 1;
      if (signal.platform !== "other") socialPlatforms.add(signal.platform);
    }

    const crossPlatformBoost =
      socialPlatforms.size >= 3 ? 1.45 : socialPlatforms.size === 2 ? 1.25 : 1.0;
    const decayedSaveScore = Math.round(rawDecaySum * crossPlatformBoost * 1000) / 1000;
    if (decayedSaveScore <= 0) continue;

    const canonicalName = pickModeString(acc.nameCounts);
    const citySlug = pickModeString(acc.cityCounts);
    if (!canonicalName || !citySlug) continue;

    const category =
      (pickModeString(acc.categoryCounts as Map<string, number>) as CanonicalPlaceCategory | null) ??
      "other";
    const jurisdiction = acc.cityJurisdiction.get(citySlug) ?? "GLOBAL";
    const address = pickModeString(acc.addressCounts);

    // Median coordinate resists single-user GPS outliers.
    acc.lats.sort((a, b) => a - b);
    acc.lngs.sort((a, b) => a - b);
    const mid = Math.floor(acc.lats.length / 2);
    const wgs84Lat = acc.lats[mid];
    const wgs84Lng = acc.lngs[mid];

    results.push({
      venueKey: acc.venueKey,
      savvyPlaceId: acc.savvyPlaceId,
      googlePlaceId: acc.googlePlaceId,
      amapId: acc.amapId,
      canonicalName,
      category,
      citySlug,
      address,
      jurisdiction,
      wgs84Lat,
      wgs84Lng,
      distinctSavers14d,
      distinctVisitors14d,
      platformBreakdown,
      decayedSaveScore,
      latestSavedAt: acc.latestSavedAt,
    });
  }

  results.sort((a, b) => {
    if (b.decayedSaveScore !== a.decayedSaveScore) return b.decayedSaveScore - a.decayedSaveScore;
    if (b.distinctSavers14d !== a.distinctSavers14d) return b.distinctSavers14d - a.distinctSavers14d;
    return a.venueKey.localeCompare(b.venueKey);
  });

  return results;
}

export function syntheticSavvyPlaceIdForOrganic(venueKey: string): string {
  const hash = createHash("sha256").update(venueKey).digest("hex").slice(0, 12);
  return `svp_org_${hash}`;
}

/**
 * Projects a k-anonymous organic trending row into a schema-valid CanonicalPlaceWithSocialLinks
 * record so iOS LiveMapTrendingSpotlightEngine lights up global trending spots with zero iOS edits.
 */
export function projectOrganicRowToCanonicalPlace(
  row: OrganicCrowdTrendingRow,
): CanonicalPlaceWithSocialLinks {
  const savvyPlaceId =
    row.savvyPlaceId && /^svp_[a-z0-9]+(?:_[a-z0-9]+)+$/.test(row.savvyPlaceId)
      ? row.savvyPlaceId
      : syntheticSavvyPlaceIdForOrganic(row.venueKey);
  const freshnessIso = row.latestSavedAt.toISOString();
  const freshnessScore = Math.round(
    Math.min(1, Math.max(0.15, row.decayedSaveScore / Math.max(1, row.distinctSavers14d * 1.4))) *
      100,
  ) / 100;
  const rawGcj02 =
    row.jurisdiction === "CN_MAINLAND" ? wgs84ToGcj02(row.wgs84Lat, row.wgs84Lng) : null;
  const gcj02 = rawGcj02 ? { lat: rawGcj02.latitude, lng: rawGcj02.longitude } : null;

  return {
    savvy_place_id: savvyPlaceId,
    canonical_name: row.canonicalName,
    localized_names: {
      zh_hant: null,
      zh_hans: null,
      en: null,
    },
    aliases: [],
    category: row.category,
    amap_type_code: null,
    city: row.citySlug,
    district: null,
    address: row.address,
    nearest_transit: null,
    region_jurisdiction: row.jurisdiction,
    canonical_wgs84: { lat: row.wgs84Lat, lng: row.wgs84Lng },
    display_gcj02: gcj02,
    coord_precision: "street",
    external_refs: {
      amap_id: row.amapId,
      google_place_id: row.googlePlaceId,
      apple_muid: null,
      overture_id: null,
      osm_id: null,
    },
    inbound_china_kit: null,
    unbiased_consensus: {
      summary: `近 14 天已有 ${row.distinctSavers14d} 位 Savvy 用戶收藏`,
      summary_en: `Saved by ${row.distinctSavers14d} Savvy users in the last 14 days`,
      highlights: [],
      highlights_en: [],
      caveats: [],
      caveats_en: [],
      anti_ad_badge: {
        zero_paid_ads: true,
        label_zh: "社群熱存",
        label_en: "Crowd Saved",
        quarantined_count: 0,
        verified_source_count: row.distinctSavers14d,
      },
      source_count: row.distinctSavers14d,
      creator_count: row.distinctSavers14d,
      platform_breakdown: { ...row.platformBreakdown },
      freshness_updated_at: freshnessIso,
      freshness_score: freshnessScore,
    },
    place_info: null,
    cover_image: null,
    pack_version: ORGANIC_PACK_VERSION,
    updated_at: freshnessIso,
    social_links: [],
  };
}

/**
 * Merges k-anonymous Layer 1 organic crowd trending rows into a canonical places list response:
 * - Existing venues (matched by savvy_place_id, google_place_id, or amap_id) receive an additive
 *   organic freshness & saver boost without duplicating the entry.
 * - Unseen global venues are appended as zero-PII organic canonical entries up to `limit`.
 */
export function mergeOrganicTrendingIntoCanonicalList(input: {
  places: readonly CanonicalPlaceWithSocialLinks[];
  organicRows: readonly OrganicCrowdTrendingRow[];
  limit: number;
}): { places: CanonicalPlaceWithSocialLinks[]; addedCount: number; boostedCount: number } {
  if (input.organicRows.length === 0) {
    return { places: [...input.places], addedCount: 0, boostedCount: 0 };
  }

  const merged = input.places.map((p) => ({
    ...p,
    unbiased_consensus: {
      ...p.unbiased_consensus,
      platform_breakdown: { ...p.unbiased_consensus.platform_breakdown },
    },
  }));

  const bySavvyId = new Map<string, number>();
  const byGoogleId = new Map<string, number>();
  const byAmapId = new Map<string, number>();
  merged.forEach((p, idx) => {
    bySavvyId.set(p.savvy_place_id, idx);
    if (p.external_refs.google_place_id) byGoogleId.set(p.external_refs.google_place_id, idx);
    if (p.external_refs.amap_id) byAmapId.set(p.external_refs.amap_id, idx);
  });

  let addedCount = 0;
  let boostedCount = 0;
  const unmatchedOrganic: CanonicalPlaceWithSocialLinks[] = [];
  const seenUnmatchedSavvy = new Set<string>();

  for (const row of input.organicRows) {
    const matchIdx =
      (row.savvyPlaceId ? bySavvyId.get(row.savvyPlaceId) : undefined) ??
      (row.googlePlaceId ? byGoogleId.get(row.googlePlaceId) : undefined) ??
      (row.amapId ? byAmapId.get(row.amapId) : undefined);

    if (matchIdx !== undefined) {
      const target = merged[matchIdx];
      target.unbiased_consensus.source_count += row.distinctSavers14d;
      target.unbiased_consensus.creator_count += row.distinctSavers14d;
      for (const [platform, count] of Object.entries(row.platformBreakdown)) {
        target.unbiased_consensus.platform_breakdown[platform] =
          (target.unbiased_consensus.platform_breakdown[platform] ?? 0) + count;
      }
      const existingFreshMs = Date.parse(target.unbiased_consensus.freshness_updated_at);
      if (!Number.isFinite(existingFreshMs) || row.latestSavedAt.getTime() > existingFreshMs) {
        target.unbiased_consensus.freshness_updated_at = row.latestSavedAt.toISOString();
      }
      boostedCount += 1;
      continue;
    }

    const projected = projectOrganicRowToCanonicalPlace(row);
    if (seenUnmatchedSavvy.has(projected.savvy_place_id)) continue;
    seenUnmatchedSavvy.add(projected.savvy_place_id);
    unmatchedOrganic.push(projected);
  }

  if (unmatchedOrganic.length > 0 && input.limit > 0) {
    const freeSlots = Math.max(0, input.limit - merged.length);
    // Reserve up to 20% of a full canonical page (capped at 25, min 1) so brand-new global
    // organic venues always reach clients even when the canonical catalog fills `limit`.
    const maxReservedTailSlots = Math.max(1, Math.min(25, Math.floor(input.limit * 0.2)));
    const totalBudgetForOrganic = Math.min(
      unmatchedOrganic.length,
      Math.max(freeSlots, maxReservedTailSlots),
      input.limit,
    );
    const toAppend = unmatchedOrganic.slice(0, totalBudgetForOrganic);
    const tailEvictions = Math.max(0, merged.length + toAppend.length - input.limit);
    if (tailEvictions > 0) {
      merged.splice(merged.length - tailEvictions, tailEvictions);
    }
    merged.push(...toAppend);
    addedCount = toAppend.length;
  }

  return { places: merged, addedCount, boostedCount };
}

export class PgOrganicCrowdTrendingStore {
  constructor(private readonly pool: Pick<pg.Pool, "query" | "connect">) {}

  /**
   * Recomputes `place_organic_trending` from `place_signal_state` joined with `places`
   * inside one transaction. Returns `{ upserted, pruned, tableMissing }`.
   */
  async refreshSnapshot(
    now: Date = new Date(),
    options: { minSavers?: number; allowMissingTable?: boolean } = {},
  ): Promise<{ upserted: number; pruned: number; tableMissing: boolean }> {
    const minSavers = Math.max(
      HARD_MIN_K_ANONYMITY_SAVERS,
      Math.floor(options.minSavers ?? DEFAULT_K_ANONYMITY_MIN_SAVERS),
    );
    const cutoffIso = new Date(
      now.getTime() - ORGANIC_TRENDING_WINDOW_DAYS * 86_400_000,
    ).toISOString();

    let signalRows: RawOrganicPlaceSignalRow[];
    try {
      const { rows } = await this.pool.query<{
        user_id: string;
        savvy_place_id: string | null;
        google_place_id: string | null;
        amap_id: string | null;
        name: string;
        category: string | null;
        city: string | null;
        address: string | null;
        latitude: number;
        longitude: number;
        coordinate_system: string | null;
        source_platform: string | null;
        saved_at: Date;
        first_visited_at: Date | null;
      }>(
        `select
           pss.user_id,
           p.savvy_place_id,
           pss.google_place_id,
           pss.amap_id,
           p.name,
           p.category,
           p.city,
           p.address,
           p.latitude,
           p.longitude,
           p.coordinate_system,
           p.source_platform,
           pss.saved_at,
           pss.first_visited_at
         from place_signal_state pss
         join places p on p.id = pss.place_id and p.user_id = pss.user_id
         where pss.saved_at >= $1::timestamptz
           and p.latitude is not null
           and p.longitude is not null`,
        [cutoffIso],
      );
      signalRows = rows.map((r) => ({
        userId: r.user_id,
        savvyPlaceId: r.savvy_place_id,
        googlePlaceId: r.google_place_id,
        amapId: r.amap_id,
        placeName: r.name,
        category: r.category,
        rawCity: r.city,
        address: r.address,
        latitude: Number(r.latitude),
        longitude: Number(r.longitude),
        coordinateSystem: r.coordinate_system,
        sourcePlatform: r.source_platform,
        savedAt: new Date(r.saved_at),
        firstVisitedAt: r.first_visited_at ? new Date(r.first_visited_at) : null,
      }));
    } catch (err) {
      if ((err as { code?: string })?.code === "42P01" && options.allowMissingTable) {
        return { upserted: 0, pruned: 0, tableMissing: true };
      }
      throw err;
    }

    const aggregated = aggregateOrganicCrowdSignals(signalRows, { now, minSavers });
    const client = await this.pool.connect();
    try {
      await client.query("begin");
      const activeKeys = aggregated.map((r) => r.venueKey);
      let pruned = 0;
      if (activeKeys.length === 0) {
        const del = await client.query("delete from place_organic_trending");
        pruned = del.rowCount ?? 0;
      } else {
        const del = await client.query(
          "delete from place_organic_trending where not (venue_key = any($1::text[]))",
          [activeKeys],
        );
        pruned = del.rowCount ?? 0;
      }

      for (const row of aggregated) {
        await client.query(
          `insert into place_organic_trending (
             venue_key, savvy_place_id, google_place_id, amap_id,
             canonical_name, category, city_slug, address, region_jurisdiction,
             wgs84_lat, wgs84_lng, distinct_savers_14d, distinct_visitors_14d,
             platform_breakdown, decayed_save_score, latest_saved_at, refreshed_at
           ) values (
             $1, $2, $3, $4,
             $5, $6, $7, $8, $9,
             $10, $11, $12, $13,
             $14::jsonb, $15, $16::timestamptz, now()
           )
           on conflict (venue_key) do update set
             savvy_place_id = coalesce(excluded.savvy_place_id, place_organic_trending.savvy_place_id),
             google_place_id = coalesce(excluded.google_place_id, place_organic_trending.google_place_id),
             amap_id = coalesce(excluded.amap_id, place_organic_trending.amap_id),
             canonical_name = excluded.canonical_name,
             category = excluded.category,
             city_slug = excluded.city_slug,
             address = coalesce(excluded.address, place_organic_trending.address),
             region_jurisdiction = excluded.region_jurisdiction,
             wgs84_lat = excluded.wgs84_lat,
             wgs84_lng = excluded.wgs84_lng,
             distinct_savers_14d = excluded.distinct_savers_14d,
             distinct_visitors_14d = excluded.distinct_visitors_14d,
             platform_breakdown = excluded.platform_breakdown,
             decayed_save_score = excluded.decayed_save_score,
             latest_saved_at = excluded.latest_saved_at,
             refreshed_at = now()`,
          [
            row.venueKey,
            row.savvyPlaceId,
            row.googlePlaceId,
            row.amapId,
            row.canonicalName,
            row.category,
            row.citySlug,
            row.address,
            row.jurisdiction,
            row.wgs84Lat,
            row.wgs84Lng,
            row.distinctSavers14d,
            row.distinctVisitors14d,
            JSON.stringify(row.platformBreakdown),
            row.decayedSaveScore,
            row.latestSavedAt.toISOString(),
          ],
        );
      }
      await client.query("commit");
      return { upserted: aggregated.length, pruned, tableMissing: false };
    } catch (err) {
      try {
        await client.query("rollback");
      } catch {
        // Ignore rollback errors.
      }
      if ((err as { code?: string })?.code === "42P01" && options.allowMissingTable) {
        return { upserted: 0, pruned: 0, tableMissing: true };
      }
      throw err;
    } finally {
      client.release();
    }
  }

  async listTrendingForQuery(query: {
    city?: string;
    jurisdiction?: RegionJurisdiction;
    category?: CanonicalPlaceCategory;
    bbox?: BoundingBox;
    limit?: number;
    now?: Date;
  }): Promise<OrganicCrowdTrendingRow[]> {
    const now = query.now ?? new Date();
    const cutoffIso = new Date(
      now.getTime() - ORGANIC_TRENDING_WINDOW_DAYS * 86_400_000,
    ).toISOString();
    const limit = Math.min(100, Math.max(1, Math.floor(query.limit ?? 30)));
    const conditions: string[] = [
      `latest_saved_at >= $1::timestamptz`,
      `distinct_savers_14d >= ${HARD_MIN_K_ANONYMITY_SAVERS}`,
    ];
    const params: unknown[] = [cutoffIso];
    const addParam = (val: unknown): string => {
      params.push(val);
      return `$${params.length}`;
    };

    if (query.city) {
      const normalized = normalizeCityIdentity(query.city);
      if (!normalized) return [];
      conditions.push(`city_slug = ${addParam(normalized.slug)}`);
    }
    if (query.jurisdiction) {
      conditions.push(`region_jurisdiction = ${addParam(query.jurisdiction)}`);
    }
    if (query.category) {
      conditions.push(`category = ${addParam(query.category)}`);
    }
    if (query.bbox) {
      conditions.push(
        `wgs84_lat between ${addParam(query.bbox.minLat)} and ${addParam(query.bbox.maxLat)}`,
      );
      if (query.bbox.minLng <= query.bbox.maxLng) {
        conditions.push(
          `wgs84_lng between ${addParam(query.bbox.minLng)} and ${addParam(query.bbox.maxLng)}`,
        );
      } else {
        // Antimeridian-crossing viewport bbox.
        conditions.push(
          `(wgs84_lng >= ${addParam(query.bbox.minLng)} or wgs84_lng <= ${addParam(query.bbox.maxLng)})`,
        );
      }
    }

    try {
      const { rows } = await this.pool.query<{
        venue_key: string;
        savvy_place_id: string | null;
        google_place_id: string | null;
        amap_id: string | null;
        canonical_name: string;
        category: CanonicalPlaceCategory;
        city_slug: string;
        address: string | null;
        region_jurisdiction: RegionJurisdiction;
        wgs84_lat: number;
        wgs84_lng: number;
        distinct_savers_14d: number;
        distinct_visitors_14d: number;
        platform_breakdown: Record<string, number> | null;
        decayed_save_score: number;
        latest_saved_at: Date;
      }>(
        `select venue_key, savvy_place_id, google_place_id, amap_id,
                canonical_name, category, city_slug, address, region_jurisdiction,
                wgs84_lat, wgs84_lng, distinct_savers_14d, distinct_visitors_14d,
                platform_breakdown, decayed_save_score, latest_saved_at
         from place_organic_trending
         where ${conditions.join(" and ")}
         order by decayed_save_score desc, distinct_savers_14d desc, venue_key asc
         limit ${addParam(limit)}`,
        params,
      );
      return rows.map((r) => ({
        venueKey: r.venue_key,
        savvyPlaceId: r.savvy_place_id,
        googlePlaceId: r.google_place_id,
        amapId: r.amap_id,
        canonicalName: r.canonical_name,
        category: r.category,
        citySlug: r.city_slug,
        address: r.address,
        jurisdiction: r.region_jurisdiction,
        wgs84Lat: Number(r.wgs84_lat),
        wgs84Lng: Number(r.wgs84_lng),
        distinctSavers14d: Number(r.distinct_savers_14d),
        distinctVisitors14d: Number(r.distinct_visitors_14d),
        platformBreakdown: r.platform_breakdown ?? {},
        decayedSaveScore: Number(r.decayed_save_score),
        latestSavedAt: new Date(r.latest_saved_at),
      }));
    } catch (err) {
      if ((err as { code?: string })?.code === "42P01") {
        return [];
      }
      throw err;
    }
  }

  /**
   * Returns active 14-day organic trending venue counts per city so Layer 2 auto-selection
   * can skip paid Monid scraping once a city reaches Layer 1 saturation.
   */
  async getReadyCountsByCity(now: Date = new Date()): Promise<Map<string, number>> {
    const counts = new Map<string, number>();
    const cutoffIso = new Date(
      now.getTime() - ORGANIC_TRENDING_WINDOW_DAYS * 86_400_000,
    ).toISOString();
    try {
      const { rows } = await this.pool.query<{ city_slug: string; ready_count: string | number }>(
        `select city_slug, count(*) as ready_count
         from place_organic_trending
         where latest_saved_at >= $1::timestamptz
           and distinct_savers_14d >= ${HARD_MIN_K_ANONYMITY_SAVERS}
         group by city_slug`,
        [cutoffIso],
      );
      for (const row of rows) {
        const count = Number(row.ready_count) || 0;
        if (count > 0) counts.set(row.city_slug, count);
      }
      return counts;
    } catch (err) {
      if ((err as { code?: string })?.code === "42P01") {
        return counts;
      }
      throw err;
    }
  }
}
