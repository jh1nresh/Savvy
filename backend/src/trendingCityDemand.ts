import { randomBytes } from "node:crypto";
import type pg from "pg";
import type { RegionJurisdiction } from "./canonicalSocialPlaces.js";
import { CITY_PRESETS } from "./monidCityIngestion.js";

export const DEFAULT_MONTHLY_TRENDING_BUDGET_USD = 15.0;
export const HARD_MAX_MONTHLY_TRENDING_BUDGET_USD = 50.0;
export const DEFAULT_WEEKLY_RUN_BUDGET_USD = 2.5;
export const DEFAULT_PER_CITY_BUDGET_USD = 0.35;
export const DEFAULT_CADENCE_DAYS = 7;
export const DEFAULT_UNLOCK_MIN_VIEWPORT_HITS = 5;
export const DEFAULT_UNLOCK_MIN_ORGANIC_SAVES = 3;
export const MAX_CONSECUTIVE_CITY_FAILURES = 3;
export const FAILURE_BACKOFF_COOLDOWN_DAYS = 14;
export const LAYER1_SATURATION_THRESHOLD = 15;

export const COLD_START_SEED_CITIES = [
  "taipei",
  "tokyo",
  "seoul",
  "hong_kong",
  "osaka",
  "shanghai",
] as const;

const CITY_NAME_ALIASES: Record<string, { slug: string; jurisdiction: RegionJurisdiction }> = {
  // Taiwan
  "台北": { slug: "taipei", jurisdiction: "TW" },
  "臺北": { slug: "taipei", jurisdiction: "TW" },
  "台北市": { slug: "taipei", jurisdiction: "TW" },
  "臺北市": { slug: "taipei", jurisdiction: "TW" },
  "taipei": { slug: "taipei", jurisdiction: "TW" },
  "taipei city": { slug: "taipei", jurisdiction: "TW" },
  "新北": { slug: "taipei", jurisdiction: "TW" },
  "新北市": { slug: "taipei", jurisdiction: "TW" },
  "new taipei": { slug: "taipei", jurisdiction: "TW" },
  "台中": { slug: "taichung", jurisdiction: "TW" },
  "臺中": { slug: "taichung", jurisdiction: "TW" },
  "台中市": { slug: "taichung", jurisdiction: "TW" },
  "taichung": { slug: "taichung", jurisdiction: "TW" },
  "台南": { slug: "tainan", jurisdiction: "TW" },
  "臺南": { slug: "tainan", jurisdiction: "TW" },
  "台南市": { slug: "tainan", jurisdiction: "TW" },
  "tainan": { slug: "tainan", jurisdiction: "TW" },
  "高雄": { slug: "kaohsiung", jurisdiction: "TW" },
  "高雄市": { slug: "kaohsiung", jurisdiction: "TW" },
  "kaohsiung": { slug: "kaohsiung", jurisdiction: "TW" },
  // HK / MO
  "香港": { slug: "hong_kong", jurisdiction: "HK_MO" },
  "hong kong": { slug: "hong_kong", jurisdiction: "HK_MO" },
  "hong_kong": { slug: "hong_kong", jurisdiction: "HK_MO" },
  "澳門": { slug: "macau", jurisdiction: "HK_MO" },
  "澳门": { slug: "macau", jurisdiction: "HK_MO" },
  "macau": { slug: "macau", jurisdiction: "HK_MO" },
  "macao": { slug: "macau", jurisdiction: "HK_MO" },
  // Mainland China
  "上海": { slug: "shanghai", jurisdiction: "CN_MAINLAND" },
  "上海市": { slug: "shanghai", jurisdiction: "CN_MAINLAND" },
  "shanghai": { slug: "shanghai", jurisdiction: "CN_MAINLAND" },
  "北京": { slug: "beijing", jurisdiction: "CN_MAINLAND" },
  "北京市": { slug: "beijing", jurisdiction: "CN_MAINLAND" },
  "beijing": { slug: "beijing", jurisdiction: "CN_MAINLAND" },
  "成都": { slug: "chengdu", jurisdiction: "CN_MAINLAND" },
  "成都市": { slug: "chengdu", jurisdiction: "CN_MAINLAND" },
  "chengdu": { slug: "chengdu", jurisdiction: "CN_MAINLAND" },
  "重慶": { slug: "chongqing", jurisdiction: "CN_MAINLAND" },
  "重庆": { slug: "chongqing", jurisdiction: "CN_MAINLAND" },
  "chongqing": { slug: "chongqing", jurisdiction: "CN_MAINLAND" },
  "深圳": { slug: "shenzhen", jurisdiction: "CN_MAINLAND" },
  "深圳市": { slug: "shenzhen", jurisdiction: "CN_MAINLAND" },
  "shenzhen": { slug: "shenzhen", jurisdiction: "CN_MAINLAND" },
  "廣州": { slug: "guangzhou", jurisdiction: "CN_MAINLAND" },
  "广州": { slug: "guangzhou", jurisdiction: "CN_MAINLAND" },
  "guangzhou": { slug: "guangzhou", jurisdiction: "CN_MAINLAND" },
  "杭州": { slug: "hangzhou", jurisdiction: "CN_MAINLAND" },
  "hangzhou": { slug: "hangzhou", jurisdiction: "CN_MAINLAND" },
  "西安": { slug: "xian", jurisdiction: "CN_MAINLAND" },
  "xi'an": { slug: "xian", jurisdiction: "CN_MAINLAND" },
  "xian": { slug: "xian", jurisdiction: "CN_MAINLAND" },
  // Japan / Korea / SEA / Global travel hubs
  "東京": { slug: "tokyo", jurisdiction: "GLOBAL" },
  "東京都": { slug: "tokyo", jurisdiction: "GLOBAL" },
  "tokyo": { slug: "tokyo", jurisdiction: "GLOBAL" },
  "大阪": { slug: "osaka", jurisdiction: "GLOBAL" },
  "大阪市": { slug: "osaka", jurisdiction: "GLOBAL" },
  "osaka": { slug: "osaka", jurisdiction: "GLOBAL" },
  "京都": { slug: "kyoto", jurisdiction: "GLOBAL" },
  "京都市": { slug: "kyoto", jurisdiction: "GLOBAL" },
  "kyoto": { slug: "kyoto", jurisdiction: "GLOBAL" },
  "福岡": { slug: "fukuoka", jurisdiction: "GLOBAL" },
  "fukuoka": { slug: "fukuoka", jurisdiction: "GLOBAL" },
  "札幌": { slug: "sapporo", jurisdiction: "GLOBAL" },
  "sapporo": { slug: "sapporo", jurisdiction: "GLOBAL" },
  "沖繩": { slug: "okinawa", jurisdiction: "GLOBAL" },
  "那霸": { slug: "okinawa", jurisdiction: "GLOBAL" },
  "okinawa": { slug: "okinawa", jurisdiction: "GLOBAL" },
  "首爾": { slug: "seoul", jurisdiction: "GLOBAL" },
  "首尔": { slug: "seoul", jurisdiction: "GLOBAL" },
  "서울": { slug: "seoul", jurisdiction: "GLOBAL" },
  "seoul": { slug: "seoul", jurisdiction: "GLOBAL" },
  "釜山": { slug: "busan", jurisdiction: "GLOBAL" },
  "부산": { slug: "busan", jurisdiction: "GLOBAL" },
  "busan": { slug: "busan", jurisdiction: "GLOBAL" },
  "曼谷": { slug: "bangkok", jurisdiction: "GLOBAL" },
  "bangkok": { slug: "bangkok", jurisdiction: "GLOBAL" },
  "清邁": { slug: "chiang_mai", jurisdiction: "GLOBAL" },
  "清迈": { slug: "chiang_mai", jurisdiction: "GLOBAL" },
  "chiang mai": { slug: "chiang_mai", jurisdiction: "GLOBAL" },
  "新加坡": { slug: "singapore", jurisdiction: "GLOBAL" },
  "singapore": { slug: "singapore", jurisdiction: "GLOBAL" },
  "吉隆坡": { slug: "kuala_lumpur", jurisdiction: "GLOBAL" },
  "kuala lumpur": { slug: "kuala_lumpur", jurisdiction: "GLOBAL" },
  "倫敦": { slug: "london", jurisdiction: "GLOBAL" },
  "伦敦": { slug: "london", jurisdiction: "GLOBAL" },
  "london": { slug: "london", jurisdiction: "GLOBAL" },
  "巴黎": { slug: "paris", jurisdiction: "GLOBAL" },
  "paris": { slug: "paris", jurisdiction: "GLOBAL" },
  "紐約": { slug: "new_york", jurisdiction: "GLOBAL" },
  "纽约": { slug: "new_york", jurisdiction: "GLOBAL" },
  "new york": { slug: "new_york", jurisdiction: "GLOBAL" },
  "new york city": { slug: "new_york", jurisdiction: "GLOBAL" },
  "舊金山": { slug: "san_francisco", jurisdiction: "GLOBAL" },
  "旧金山": { slug: "san_francisco", jurisdiction: "GLOBAL" },
  "san francisco": { slug: "san_francisco", jurisdiction: "GLOBAL" },
  "洛杉磯": { slug: "los_angeles", jurisdiction: "GLOBAL" },
  "洛杉矶": { slug: "los_angeles", jurisdiction: "GLOBAL" },
  "los angeles": { slug: "los_angeles", jurisdiction: "GLOBAL" },
  "巴塞隆納": { slug: "barcelona", jurisdiction: "GLOBAL" },
  "巴塞罗那": { slug: "barcelona", jurisdiction: "GLOBAL" },
  "barcelona": { slug: "barcelona", jurisdiction: "GLOBAL" },
  "雪梨": { slug: "sydney", jurisdiction: "GLOBAL" },
  "悉尼": { slug: "sydney", jurisdiction: "GLOBAL" },
  "sydney": { slug: "sydney", jurisdiction: "GLOBAL" },
  "墨爾本": { slug: "melbourne", jurisdiction: "GLOBAL" },
  "墨尔本": { slug: "melbourne", jurisdiction: "GLOBAL" },
  "melbourne": { slug: "melbourne", jurisdiction: "GLOBAL" },
};

export interface NormalizedCityIdentity {
  slug: string;
  jurisdiction: RegionJurisdiction;
}

/**
 * Normalizes a localized or free-form city name into a canonical slug matching
 * `^[a-z0-9_-]{2,48}$`. Returns null for empty, overly long, or unmapped non-ASCII inputs.
 */
export function normalizeCityIdentity(
  rawCity: string | null | undefined,
  jurisdictionHint?: RegionJurisdiction,
): NormalizedCityIdentity | null {
  if (!rawCity) return null;
  const trimmed = rawCity.trim();
  if (!trimmed || trimmed.length > 80) return null;

  const lowered = trimmed.toLowerCase().replace(/\s+/g, " ");
  const directAlias = CITY_NAME_ALIASES[lowered] ?? CITY_NAME_ALIASES[trimmed];
  if (directAlias) {
    return {
      slug: directAlias.slug,
      jurisdiction: jurisdictionHint ?? directAlias.jurisdiction,
    };
  }

  // Strip common trailing administrative suffixes (e.g. "Kyoto City", "Taipei Prefecture").
  const stripped = lowered
    .replace(/\s+(?:city|prefecture|metropolitan|municipality|county)$/i, "")
    .replace(/[市縣县]$/, "")
    .trim();
  const strippedAlias = CITY_NAME_ALIASES[stripped];
  if (strippedAlias) {
    return {
      slug: strippedAlias.slug,
      jurisdiction: jurisdictionHint ?? strippedAlias.jurisdiction,
    };
  }

  // Only allow clean ASCII slugs for arbitrary global cities (reject pure CJK/emoji/garbage).
  if (!/^[a-z0-9][a-z0-9\s'._-]{1,60}$/i.test(stripped)) {
    return null;
  }
  const slug = stripped
    .replace(/['.]/g, "")
    .replace(/[^a-z0-9_-]+/g, "_")
    .replace(/^_+|_+$/g, "");
  if (slug.length < 2 || slug.length > 48 || !/^[a-z0-9_-]{2,48}$/.test(slug)) {
    return null;
  }
  const preset = CITY_PRESETS[slug];
  return {
    slug,
    jurisdiction: jurisdictionHint ?? preset?.jurisdiction ?? "GLOBAL",
  };
}

export interface CityDemandRecord {
  citySlug: string;
  jurisdiction: RegionJurisdiction;
  viewportHits7d: number;
  organicSaves7d: number;
  lastRefreshedAt: Date | null;
  lastFailedAt?: Date | null;
  consecutiveFailures: number;
  updatedAt?: Date | null;
  /** Optional Layer 1 count: cities already saturated by organic saves can skip paid scraping. */
  organicTrendingReadyCount?: number;
}

export interface AutoRefreshSelectionInput {
  demandRows: readonly CityDemandRecord[];
  seedCities?: readonly string[];
  monthSpentUsd: number;
  monthlyBudgetUsd?: number;
  runBudgetUsd?: number;
  perCityBudgetUsd?: number;
  cadenceDays?: number;
  minViewportHits?: number;
  minOrganicSaves?: number;
  maxCities?: number;
  now?: Date;
}

export interface SelectedRefreshCity {
  citySlug: string;
  jurisdiction: RegionJurisdiction;
  source: "active_demand" | "cold_start_seed";
  priorityScore: number;
  viewportHits7d: number;
  organicSaves7d: number;
  daysSinceRefresh: number | null;
  allocatedBudgetUsd: number;
}

export interface SkippedRefreshCity {
  citySlug: string;
  reason:
    | "fresh_within_cadence"
    | "below_demand_threshold"
    | "failure_backoff"
    | "layer1_saturated"
    | "budget_cap";
}

export interface AutoRefreshSelectionPlan {
  selected: SelectedRefreshCity[];
  skipped: SkippedRefreshCity[];
  monthSpentUsd: number;
  monthlyBudgetUsd: number;
  remainingMonthlyBudgetUsd: number;
  effectiveRunBudgetUsd: number;
  plannedRunSpendUsd: number;
  budgetExhausted: boolean;
}

function roundUsd(value: number): number {
  return Math.round(value * 10_000) / 10_000;
}

function clampFinite(value: number | undefined, fallback: number, min: number, max: number): number {
  if (value === undefined || !Number.isFinite(value)) return fallback;
  return Math.min(max, Math.max(min, value));
}

/**
 * Pure, deterministic Layer 2 active-city auto-selector enforcing both
 * monthly hard budget ceiling (`monthlyBudgetUsd`) and per-run cap (`runBudgetUsd`).
 */
export function selectCitiesForAutoRefresh(
  input: AutoRefreshSelectionInput,
): AutoRefreshSelectionPlan {
  const now = input.now ?? new Date();
  const monthlyBudgetUsd = clampFinite(
    input.monthlyBudgetUsd,
    DEFAULT_MONTHLY_TRENDING_BUDGET_USD,
    0.05,
    HARD_MAX_MONTHLY_TRENDING_BUDGET_USD,
  );
  const perCityBudgetUsd = clampFinite(
    input.perCityBudgetUsd,
    DEFAULT_PER_CITY_BUDGET_USD,
    0.05,
    2.0,
  );
  const runBudgetUsd = clampFinite(input.runBudgetUsd, DEFAULT_WEEKLY_RUN_BUDGET_USD, 0.05, 5.0);
  const cadenceDays = clampFinite(input.cadenceDays, DEFAULT_CADENCE_DAYS, 1, 90);
  const minViewportHits = clampFinite(
    input.minViewportHits,
    DEFAULT_UNLOCK_MIN_VIEWPORT_HITS,
    1,
    10_000,
  );
  const minOrganicSaves = clampFinite(
    input.minOrganicSaves,
    DEFAULT_UNLOCK_MIN_ORGANIC_SAVES,
    1,
    10_000,
  );
  const maxCities = Math.floor(clampFinite(input.maxCities, 12, 1, 24));
  const monthSpentUsd = roundUsd(
    Number.isFinite(input.monthSpentUsd) && input.monthSpentUsd > 0 ? input.monthSpentUsd : 0,
  );
  const remainingMonthlyBudgetUsd = roundUsd(Math.max(0, monthlyBudgetUsd - monthSpentUsd));
  const effectiveRunBudgetUsd = roundUsd(Math.min(runBudgetUsd, remainingMonthlyBudgetUsd));

  if (effectiveRunBudgetUsd + 1e-6 < perCityBudgetUsd) {
    return {
      selected: [],
      skipped: [],
      monthSpentUsd,
      monthlyBudgetUsd,
      remainingMonthlyBudgetUsd,
      effectiveRunBudgetUsd,
      plannedRunSpendUsd: 0,
      budgetExhausted: true,
    };
  }

  // Merge demand rows and cold-start seed cities into one deduplicated map.
  const seedSet = new Set(
    (input.seedCities ?? COLD_START_SEED_CITIES)
      .map((s) => normalizeCityIdentity(s)?.slug)
      .filter((s): s is string => Boolean(s)),
  );
  const merged = new Map<string, CityDemandRecord>();
  for (const row of input.demandRows) {
    const normalized = normalizeCityIdentity(row.citySlug, row.jurisdiction);
    if (!normalized) continue;
    const existing = merged.get(normalized.slug);
    if (!existing) {
      merged.set(normalized.slug, {
        ...row,
        citySlug: normalized.slug,
        jurisdiction: normalized.jurisdiction,
        viewportHits7d: Math.max(0, Math.floor(row.viewportHits7d || 0)),
        organicSaves7d: Math.max(0, Math.floor(row.organicSaves7d || 0)),
        consecutiveFailures: Math.max(0, Math.floor(row.consecutiveFailures || 0)),
      });
    } else {
      merged.set(normalized.slug, {
        citySlug: normalized.slug,
        jurisdiction: existing.jurisdiction,
        viewportHits7d: existing.viewportHits7d + Math.max(0, Math.floor(row.viewportHits7d || 0)),
        organicSaves7d: existing.organicSaves7d + Math.max(0, Math.floor(row.organicSaves7d || 0)),
        lastRefreshedAt:
          existing.lastRefreshedAt && row.lastRefreshedAt
            ? existing.lastRefreshedAt > row.lastRefreshedAt
              ? existing.lastRefreshedAt
              : row.lastRefreshedAt
            : (existing.lastRefreshedAt ?? row.lastRefreshedAt),
        consecutiveFailures: Math.max(existing.consecutiveFailures, row.consecutiveFailures || 0),
        lastFailedAt:
          existing.lastFailedAt && row.lastFailedAt
            ? existing.lastFailedAt > row.lastFailedAt
              ? existing.lastFailedAt
              : row.lastFailedAt
            : (existing.lastFailedAt ?? row.lastFailedAt),
        updatedAt: existing.updatedAt ?? row.updatedAt,
        organicTrendingReadyCount: Math.max(
          existing.organicTrendingReadyCount ?? 0,
          row.organicTrendingReadyCount ?? 0,
        ),
      });
    }
  }
  for (const seedSlug of seedSet) {
    if (!merged.has(seedSlug)) {
      const preset = CITY_PRESETS[seedSlug];
      merged.set(seedSlug, {
        citySlug: seedSlug,
        jurisdiction: preset?.jurisdiction ?? "GLOBAL",
        viewportHits7d: 0,
        organicSaves7d: 0,
        lastRefreshedAt: null,
        consecutiveFailures: 0,
      });
    }
  }

  const eligible: SelectedRefreshCity[] = [];
  const skipped: SkippedRefreshCity[] = [];
  const msPerDay = 86_400_000;

  for (const row of merged.values()) {
    const isSeed = seedSet.has(row.citySlug);

    // Layer 1 handoff: if organic user saves already saturate this city, skip paid scraping.
    if ((row.organicTrendingReadyCount ?? 0) >= LAYER1_SATURATION_THRESHOLD) {
      skipped.push({ citySlug: row.citySlug, reason: "layer1_saturated" });
      continue;
    }

    // Failure backoff: pause cities that failed 3+ consecutive times for 14 days
    // measured from the last refresh failure (never from viewport/save activity updates).
    if (row.consecutiveFailures >= MAX_CONSECUTIVE_CITY_FAILURES) {
      const daysSinceFailure = row.lastFailedAt
        ? (now.getTime() - row.lastFailedAt.getTime()) / msPerDay
        : 0;
      if (daysSinceFailure < FAILURE_BACKOFF_COOLDOWN_DAYS) {
        skipped.push({ citySlug: row.citySlug, reason: "failure_backoff" });
        continue;
      }
    }

    // Cadence check: skip cities refreshed recently.
    let daysSinceRefresh: number | null = null;
    if (row.lastRefreshedAt) {
      daysSinceRefresh = Math.max(0, (now.getTime() - row.lastRefreshedAt.getTime()) / msPerDay);
      if (daysSinceRefresh < cadenceDays) {
        skipped.push({ citySlug: row.citySlug, reason: "fresh_within_cadence" });
        continue;
      }
    }

    const unlockedByDemand =
      row.viewportHits7d >= minViewportHits || row.organicSaves7d >= minOrganicSaves;
    if (!unlockedByDemand && !isSeed) {
      skipped.push({ citySlug: row.citySlug, reason: "below_demand_threshold" });
      continue;
    }

    // Active demand cities always outrank zero-demand cold-start seeds (0.5 base weight).
    const demandWeight = unlockedByDemand
      ? Math.max(1, 2 * row.organicSaves7d + row.viewportHits7d)
      : 0.5 + 0.1 * (2 * row.organicSaves7d + row.viewportHits7d);
    const stalenessMultiplier =
      daysSinceRefresh === null
        ? 3.0
        : Math.min(3.0, Math.max(1.0, daysSinceRefresh / cadenceDays));
    const priorityScore = Math.round(demandWeight * stalenessMultiplier * 100) / 100;

    eligible.push({
      citySlug: row.citySlug,
      jurisdiction: row.jurisdiction,
      source: unlockedByDemand ? "active_demand" : "cold_start_seed",
      priorityScore,
      viewportHits7d: row.viewportHits7d,
      organicSaves7d: row.organicSaves7d,
      daysSinceRefresh: daysSinceRefresh === null ? null : Math.round(daysSinceRefresh * 10) / 10,
      allocatedBudgetUsd: perCityBudgetUsd,
    });
  }

  eligible.sort((a, b) => {
    if (a.source !== b.source) {
      return a.source === "active_demand" ? -1 : 1;
    }
    if (b.priorityScore !== a.priorityScore) return b.priorityScore - a.priorityScore;
    return a.citySlug.localeCompare(b.citySlug);
  });

  const selected: SelectedRefreshCity[] = [];
  let plannedRunSpendUsd = 0;

  for (const candidate of eligible) {
    if (selected.length >= maxCities) {
      skipped.push({ citySlug: candidate.citySlug, reason: "budget_cap" });
      continue;
    }
    if (roundUsd(plannedRunSpendUsd + perCityBudgetUsd) > effectiveRunBudgetUsd + 1e-6) {
      skipped.push({ citySlug: candidate.citySlug, reason: "budget_cap" });
      continue;
    }
    selected.push(candidate);
    plannedRunSpendUsd = roundUsd(plannedRunSpendUsd + perCityBudgetUsd);
  }

  return {
    selected,
    skipped,
    monthSpentUsd,
    monthlyBudgetUsd,
    remainingMonthlyBudgetUsd,
    effectiveRunBudgetUsd,
    plannedRunSpendUsd,
    budgetExhausted: false,
  };
}

export interface RefreshRunLogEntry {
  citySlug: string;
  jurisdiction: RegionJurisdiction;
  mode: "auto" | "manual" | "dry_run";
  status: "reserved" | "applied" | "failed" | "skipped_budget" | "skipped_grounding";
  estimatedUsd: number;
  placesUpserted: number;
  verifiedLinksUpserted: number;
  errorMessage?: string | null;
}

export interface BudgetReservationResult {
  reserved: boolean;
  runId: string | null;
  monthSpentUsd: number;
}

export function generateRefreshRunId(citySlug: string): string {
  const safeSlug = citySlug.replace(/[^a-z0-9_-]/g, "").slice(0, 20) || "city";
  return `trr_${safeSlug}_${randomBytes(6).toString("hex")}`;
}

export class PgTrendingCityDemandStore {
  constructor(private readonly pool: Pick<pg.Pool, "query" | "connect">) {}

  async getCurrentMonthSpentUsd(
    now: Date = new Date(),
    options: { allowMissingTable?: boolean } = {},
  ): Promise<number> {
    try {
      const { rows } = await this.pool.query<{ spent: string | number | null }>(
        `select coalesce(sum(estimated_usd), 0) as spent
         from trending_refresh_runs
         where created_at >= date_trunc('month', $1::timestamptz)
           and status in ('reserved', 'applied', 'failed')`,
        [now.toISOString()],
      );
      const raw = Number(rows[0]?.spent ?? 0);
      return Number.isFinite(raw) && raw > 0 ? roundUsd(raw) : 0;
    } catch (err) {
      if ((err as { code?: string })?.code === "42P01") {
        if (options.allowMissingTable) {
          return 0;
        }
        throw new Error(
          "Live trending refresh failed closed: trending_refresh_runs ledger table is missing (apply backend/sql/trending-city-demand.sql first)",
        );
      }
      throw err;
    }
  }

  /**
   * Atomically checks the current-month spend under a Postgres transaction advisory lock
   * and inserts a durable 'reserved' ledger row BEFORE any paid Monid API call begins.
   * Fails closed if the ledger table is unavailable.
   */
  async reserveCityBudgetSlot(input: {
    citySlug: string;
    jurisdiction: RegionJurisdiction;
    mode: "auto" | "manual";
    cityCapUsd: number;
    monthlyBudgetUsd: number;
    now?: Date;
  }): Promise<BudgetReservationResult> {
    const now = input.now ?? new Date();
    const cityCapUsd = roundUsd(Math.max(0, input.cityCapUsd));
    const client = await this.pool.connect();
    try {
      await client.query("begin");
      await client.query(
        "select pg_advisory_xact_lock(hashtextextended('savvy_trending_monthly_budget', 0))",
      );
      const { rows } = await client.query<{ spent: string | number | null }>(
        `select coalesce(sum(estimated_usd), 0) as spent
         from trending_refresh_runs
         where created_at >= date_trunc('month', $1::timestamptz)
           and status in ('reserved', 'applied', 'failed')`,
        [now.toISOString()],
      );
      const rawSpent = Number(rows[0]?.spent ?? 0);
      const currentSpent = Number.isFinite(rawSpent) && rawSpent > 0 ? roundUsd(rawSpent) : 0;
      if (roundUsd(currentSpent + cityCapUsd) > input.monthlyBudgetUsd + 1e-6) {
        await client.query("rollback");
        return { reserved: false, runId: null, monthSpentUsd: currentSpent };
      }
      const runId = generateRefreshRunId(input.citySlug);
      await client.query(
        `insert into trending_refresh_runs (
           run_id, city_slug, region_jurisdiction, mode, status,
           estimated_usd, places_upserted, verified_links_upserted, error_message
         ) values ($1, $2, $3, $4, 'reserved', $5, 0, 0, null)`,
        [runId, input.citySlug, input.jurisdiction, input.mode, cityCapUsd],
      );
      await client.query("commit");
      return {
        reserved: true,
        runId,
        monthSpentUsd: roundUsd(currentSpent + cityCapUsd),
      };
    } catch (err) {
      try {
        await client.query("rollback");
      } catch {
        // Ignore secondary rollback errors.
      }
      if ((err as { code?: string })?.code === "42P01") {
        throw new Error(
          "Live trending refresh failed closed: trending_refresh_runs ledger table is missing (apply backend/sql/trending-city-demand.sql first)",
        );
      }
      throw err;
    } finally {
      client.release();
    }
  }

  async finalizeReservedRefreshRun(input: {
    runId: string;
    citySlug: string;
    jurisdiction: RegionJurisdiction;
    status: "applied" | "failed";
    placesUpserted: number;
    verifiedLinksUpserted: number;
    errorMessage?: string | null;
  }): Promise<void> {
    await this.pool.query(
      `update trending_refresh_runs
       set status = $2,
           places_upserted = $3,
           verified_links_upserted = $4,
           error_message = $5
       where run_id = $1`,
      [
        input.runId,
        input.status,
        Math.max(0, Math.floor(input.placesUpserted)),
        Math.max(0, Math.floor(input.verifiedLinksUpserted)),
        input.errorMessage ? input.errorMessage.slice(0, 500) : null,
      ],
    );
    if (input.status === "applied") {
      await this.pool.query(
        `insert into trending_city_demand (
           city_slug, region_jurisdiction, last_refreshed_at, last_failed_at, consecutive_failures, updated_at
         ) values ($1, $2, now(), null, 0, now())
         on conflict (city_slug) do update set
           last_refreshed_at = now(),
           last_failed_at = null,
           consecutive_failures = 0,
           updated_at = now()`,
        [input.citySlug, input.jurisdiction],
      );
    } else {
      await this.pool.query(
        `insert into trending_city_demand (
           city_slug, region_jurisdiction, last_failed_at, consecutive_failures, updated_at
         ) values ($1, $2, now(), 1, now())
         on conflict (city_slug) do update set
           last_failed_at = now(),
           consecutive_failures = trending_city_demand.consecutive_failures + 1,
           updated_at = now()`,
        [input.citySlug, input.jurisdiction],
      );
    }
  }

  async listActiveCityDemand(now: Date = new Date()): Promise<CityDemandRecord[]> {
    const bySlug = new Map<string, CityDemandRecord>();

    // 1. Read persisted viewport + organic demand counters if table exists.
    try {
      const { rows } = await this.pool.query<{
        city_slug: string;
        region_jurisdiction: RegionJurisdiction;
        viewport_hits_7d: number;
        organic_saves_7d: number;
        window_started_at: Date;
        last_refreshed_at: Date | null;
        last_failed_at: Date | null;
        consecutive_failures: number;
        updated_at: Date;
      }>(
        `select city_slug, region_jurisdiction, viewport_hits_7d, organic_saves_7d,
                window_started_at, last_refreshed_at, last_failed_at, consecutive_failures, updated_at
         from trending_city_demand`,
      );
      const sevenDaysAgo = now.getTime() - 7 * 86_400_000;
      for (const row of rows) {
        const windowFresh = new Date(row.window_started_at).getTime() >= sevenDaysAgo;
        bySlug.set(row.city_slug, {
          citySlug: row.city_slug,
          jurisdiction: row.region_jurisdiction,
          viewportHits7d: windowFresh ? Number(row.viewport_hits_7d) || 0 : 0,
          organicSaves7d: windowFresh ? Number(row.organic_saves_7d) || 0 : 0,
          lastRefreshedAt: row.last_refreshed_at ? new Date(row.last_refreshed_at) : null,
          lastFailedAt: row.last_failed_at ? new Date(row.last_failed_at) : null,
          consecutiveFailures: Number(row.consecutive_failures) || 0,
          updatedAt: row.updated_at ? new Date(row.updated_at) : null,
        });
      }
    } catch (err) {
      if ((err as { code?: string })?.code !== "42P01") throw err;
    }

    // 2. Fold in real 7-day saved places per city so existing user activity drives Layer 2 immediately.
    try {
      const { rows } = await this.pool.query<{ raw_city: string; save_count: string | number }>(
        `select btrim(city) as raw_city, count(*) as save_count
         from places
         where created_at >= ($1::timestamptz - interval '7 days')
           and nullif(btrim(city), '') is not null
         group by btrim(city)
         limit 200`,
        [now.toISOString()],
      );
      for (const row of rows) {
        const normalized = normalizeCityIdentity(row.raw_city);
        if (!normalized) continue;
        const count = Number(row.save_count) || 0;
        if (count <= 0) continue;
        const existing = bySlug.get(normalized.slug);
        if (existing) {
          existing.organicSaves7d = Math.max(existing.organicSaves7d, count);
        } else {
          bySlug.set(normalized.slug, {
            citySlug: normalized.slug,
            jurisdiction: normalized.jurisdiction,
            viewportHits7d: 0,
            organicSaves7d: count,
            lastRefreshedAt: null,
            lastFailedAt: null,
            consecutiveFailures: 0,
          });
        }
      }
    } catch (err) {
      if ((err as { code?: string })?.code !== "42P01") throw err;
    }

    // 3. Fold in Layer 1 organic crowd trending counts per city so saturated cities
    // automatically skip paid Monid scraping.
    try {
      const { rows } = await this.pool.query<{ city_slug: string; ready_count: string | number }>(
        `select city_slug, count(*) as ready_count
         from place_organic_trending
         where latest_saved_at >= ($1::timestamptz - interval '14 days')
           and distinct_savers_14d >= 3
         group by city_slug`,
        [now.toISOString()],
      );
      for (const row of rows) {
        const count = Number(row.ready_count) || 0;
        if (count <= 0) continue;
        const existing = bySlug.get(row.city_slug);
        if (existing) {
          existing.organicTrendingReadyCount = count;
        } else {
          const normalized = normalizeCityIdentity(row.city_slug);
          if (normalized) {
            bySlug.set(normalized.slug, {
              citySlug: normalized.slug,
              jurisdiction: normalized.jurisdiction,
              viewportHits7d: 0,
              organicSaves7d: 0,
              lastRefreshedAt: null,
              lastFailedAt: null,
              consecutiveFailures: 0,
              organicTrendingReadyCount: count,
            });
          }
        }
      }
    } catch (err) {
      if ((err as { code?: string })?.code !== "42P01") throw err;
    }

    return Array.from(bySlug.values());
  }

  async recordRefreshRun(entry: RefreshRunLogEntry): Promise<void> {
    const runId = generateRefreshRunId(entry.citySlug);
    await this.pool.query(
      `insert into trending_refresh_runs (
         run_id, city_slug, region_jurisdiction, mode, status,
         estimated_usd, places_upserted, verified_links_upserted, error_message
       ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
      [
        runId,
        entry.citySlug,
        entry.jurisdiction,
        entry.mode,
        entry.status,
        roundUsd(Math.max(0, entry.estimatedUsd)),
        Math.max(0, Math.floor(entry.placesUpserted)),
        Math.max(0, Math.floor(entry.verifiedLinksUpserted)),
        entry.errorMessage ? entry.errorMessage.slice(0, 500) : null,
      ],
    );
    if (entry.status === "applied") {
      await this.pool.query(
        `insert into trending_city_demand (
           city_slug, region_jurisdiction, last_refreshed_at, last_failed_at, consecutive_failures, updated_at
         ) values ($1, $2, now(), null, 0, now())
         on conflict (city_slug) do update set
           last_refreshed_at = now(),
           last_failed_at = null,
           consecutive_failures = 0,
           updated_at = now()`,
        [entry.citySlug, entry.jurisdiction],
      );
    } else if (entry.status === "failed") {
      await this.pool.query(
        `insert into trending_city_demand (
           city_slug, region_jurisdiction, last_failed_at, consecutive_failures, updated_at
         ) values ($1, $2, now(), 1, now())
         on conflict (city_slug) do update set
           last_failed_at = now(),
           consecutive_failures = trending_city_demand.consecutive_failures + 1,
           updated_at = now()`,
        [entry.citySlug, entry.jurisdiction],
      );
    }
  }
}

interface PendingCityDelta {
  jurisdiction: RegionJurisdiction;
  viewportHits: number;
  organicSaves: number;
}

/**
 * Bounded, zero-PII, non-blocking collector that batches city viewport hits and
 * save signals into a single UNNEST upsert against `trending_city_demand`.
 */
export class CityDemandCollector {
  private readonly buffer = new Map<string, PendingCityDelta>();
  private readonly maxBufferedCities: number;
  private readonly flushThreshold: number;
  private pendingEvents = 0;
  private flushInFlight: Promise<void> | null = null;
  private disabledMissingTable = false;
  private timer: ReturnType<typeof setInterval> | null = null;

  constructor(
    private readonly queryFn: (sql: string, params: unknown[]) => Promise<unknown>,
    options: { maxBufferedCities?: number; flushThreshold?: number; flushIntervalMs?: number } = {},
  ) {
    this.maxBufferedCities = options.maxBufferedCities ?? 256;
    this.flushThreshold = options.flushThreshold ?? 64;
    if (options.flushIntervalMs && options.flushIntervalMs > 0) {
      this.timer = setInterval(() => {
        void this.flush();
      }, options.flushIntervalMs);
      this.timer.unref?.();
    }
  }

  recordViewportHit(rawCity: string | null | undefined, jurisdiction?: RegionJurisdiction): void {
    this.record(rawCity, 1, 0, jurisdiction);
  }

  recordOrganicSave(rawCity: string | null | undefined, jurisdiction?: RegionJurisdiction): void {
    this.record(rawCity, 0, 1, jurisdiction);
  }

  private record(
    rawCity: string | null | undefined,
    viewportDelta: number,
    saveDelta: number,
    jurisdiction?: RegionJurisdiction,
  ): void {
    if (this.disabledMissingTable) return;
    const normalized = normalizeCityIdentity(rawCity, jurisdiction);
    if (!normalized) return;

    const existing = this.buffer.get(normalized.slug);
    if (existing) {
      existing.viewportHits += viewportDelta;
      existing.organicSaves += saveDelta;
    } else if (this.buffer.size < this.maxBufferedCities) {
      this.buffer.set(normalized.slug, {
        jurisdiction: normalized.jurisdiction,
        viewportHits: viewportDelta,
        organicSaves: saveDelta,
      });
    } else {
      return;
    }

    this.pendingEvents += viewportDelta + saveDelta;
    if (this.pendingEvents >= this.flushThreshold) {
      void this.flush();
    }
  }

  get bufferedCityCount(): number {
    return this.buffer.size;
  }

  async flush(): Promise<void> {
    if (this.disabledMissingTable || this.buffer.size === 0) return;
    if (this.flushInFlight) return this.flushInFlight;

    const snapshot = Array.from(this.buffer.entries());
    this.buffer.clear();
    this.pendingEvents = 0;

    const slugs = snapshot.map(([slug]) => slug);
    const jurisdictions = snapshot.map(([, d]) => d.jurisdiction);
    const viewportDeltas = snapshot.map(([, d]) => d.viewportHits);
    const saveDeltas = snapshot.map(([, d]) => d.organicSaves);

    this.flushInFlight = (async () => {
      try {
        await this.queryFn(
          `insert into trending_city_demand (
             city_slug, region_jurisdiction, viewport_hits_7d, organic_saves_7d,
             window_started_at, last_demand_at, updated_at
           )
           select s, j, v, o, now(), now(), now()
           from unnest($1::text[], $2::text[], $3::int[], $4::int[]) as t(s, j, v, o)
           on conflict (city_slug) do update set
             viewport_hits_7d = case
               when trending_city_demand.window_started_at < now() - interval '7 days'
                 then excluded.viewport_hits_7d
               else trending_city_demand.viewport_hits_7d + excluded.viewport_hits_7d
             end,
             organic_saves_7d = case
               when trending_city_demand.window_started_at < now() - interval '7 days'
                 then excluded.organic_saves_7d
               else trending_city_demand.organic_saves_7d + excluded.organic_saves_7d
             end,
             window_started_at = case
               when trending_city_demand.window_started_at < now() - interval '7 days'
                 then now()
               else trending_city_demand.window_started_at
             end,
             last_demand_at = now(),
             updated_at = now()`,
          [slugs, jurisdictions, viewportDeltas, saveDeltas],
        );
      } catch (err) {
        if ((err as { code?: string })?.code === "42P01") {
          this.disabledMissingTable = true;
        }
        // Fault-tolerant by contract: demand telemetry must never fail user requests.
      } finally {
        this.flushInFlight = null;
      }
    })();

    return this.flushInFlight;
  }

  stop(): void {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }
}
