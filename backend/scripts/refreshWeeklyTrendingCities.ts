#!/usr/bin/env tsx
import { readFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";
import {
  PgCanonicalSocialPlacesStore,
  parseCanonicalSocialPlacePack,
  type RegionJurisdiction,
} from "../src/canonicalSocialPlaces.js";
import { PgOrganicCrowdTrendingStore } from "../src/organicCrowdTrending.js";
import {
  createMonidClientFromEnv,
  describeSocialSourceConfig,
  hasSocialSourceCredentials,
  regionalSocialRouting,
} from "../src/monidSocialSource.js";
import {
  ingestCityFromMonid,
  resolveCityPreset,
} from "../src/monidCityIngestion.js";
import {
  COLD_START_SEED_CITIES,
  DEFAULT_MONTHLY_TRENDING_BUDGET_USD,
  HARD_MAX_MONTHLY_TRENDING_BUDGET_USD,
  normalizeCityIdentity,
  PgTrendingCityDemandStore,
  selectCitiesForAutoRefresh,
  type AutoRefreshSelectionPlan,
} from "../src/trendingCityDemand.js";

const { Pool } = pg;

export const DEFAULT_WEEKLY_TRENDING_CITIES = COLD_START_SEED_CITIES;
export const MAX_TOTAL_BUDGET_USD = 5.0;
export const MAX_CITIES_PER_RUN = 12;

function usage(): void {
  console.error(
    "Usage: tsx scripts/refreshWeeklyTrendingCities.ts [--mode auto|manual] [--cities taipei,tokyo] [--limit <1..20>] [--max-budget-per-city-usd <usd>] [--max-total-budget-usd <usd>] [--max-monthly-budget-usd <usd>] [--dry-run]",
  );
}

async function loadLocalEnvIfPresent(): Promise<void> {
  const backendDir = resolve(dirname(fileURLToPath(import.meta.url)), "..");
  for (const name of [".env", ".env.local"]) {
    try {
      const content = await readFile(resolve(backendDir, name), "utf8");
      for (const rawLine of content.split(/\r?\n/)) {
        const line = rawLine.trim();
        if (!line || line.startsWith("#")) continue;
        const idx = line.indexOf("=");
        if (idx <= 0) continue;
        const key = line.slice(0, idx).trim();
        let value = line.slice(idx + 1).trim();
        if (
          (value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))
        ) {
          value = value.slice(1, -1);
        }
        if (key && !(key in process.env)) {
          process.env[key] = value;
        }
      }
    } catch {
      // Optional local env file.
    }
  }
}

function missingGroundingKeyReason(
  jurisdiction: string,
  env: NodeJS.ProcessEnv,
): string | null {
  if (jurisdiction === "CN_MAINLAND") {
    const hasAmap = Boolean(
      env.AMAP_WEB_SERVICE_KEY?.trim() ||
        env.AMAP_API_KEY?.trim() ||
        env.AMAP_INTERNATIONAL_WEB_SERVICE_KEY?.trim() ||
        env.AMAP_INTERNATIONAL_API_KEY?.trim(),
    );
    return hasAmap
      ? null
      : "Missing AMAP_WEB_SERVICE_KEY for CN_MAINLAND venue grounding (skipped before spending Monid credits)";
  }
  const hasGoogle = Boolean(env.GOOGLE_PLACES_API_KEY?.trim());
  return hasGoogle
    ? null
    : "Missing GOOGLE_PLACES_API_KEY for non-mainland venue grounding (skipped before spending Monid credits)";
}

interface CityRefreshReceipt {
  city: string;
  jurisdiction: string;
  source: "active_demand" | "cold_start_seed" | "manual";
  status: "dry_run" | "applied" | "failed" | "skipped_budget" | "skipped_grounding";
  places_ingested: number;
  verified_links_ingested: number;
  estimated_budget_cap_usd: number;
  error?: string;
}

function createPgPool(databaseUrl: string): pg.Pool {
  return new Pool({
    connectionString: databaseUrl,
    options: "-c search_path=public",
    ssl:
      databaseUrl.includes("localhost") || databaseUrl.includes("127.0.0.1")
        ? undefined
        : { rejectUnauthorized: false },
  });
}

async function main(): Promise<void> {
  await loadLocalEnvIfPresent();
  const args = process.argv.slice(2);
  let mode: "auto" | "manual" = "auto";
  let explicitMode = false;
  let rawCities = "";
  let limitPerPlatform = 8;
  let maxBudgetPerCityUsd = 0.35;
  let maxTotalBudgetUsd = 2.5;
  let maxMonthlyBudgetUsd = Number(
    process.env.MONTHLY_TRENDING_BUDGET_USD?.trim() || DEFAULT_MONTHLY_TRENDING_BUDGET_USD,
  );
  let dryRun = false;

  for (let i = 0; i < args.length; i += 1) {
    const arg = args[i];
    if (arg === "--mode") {
      const value = (args[++i] ?? "").trim().toLowerCase();
      if (value !== "auto" && value !== "manual") {
        console.error("--mode must be 'auto' or 'manual'");
        process.exit(2);
      }
      mode = value;
      explicitMode = true;
    } else if (arg === "--cities") {
      rawCities = args[++i] ?? "";
    } else if (arg === "--limit") {
      limitPerPlatform = Number(args[++i] ?? "8");
    } else if (arg === "--max-budget-per-city-usd") {
      maxBudgetPerCityUsd = Number(args[++i] ?? "0.35");
    } else if (arg === "--max-total-budget-usd") {
      maxTotalBudgetUsd = Number(args[++i] ?? "2.5");
    } else if (arg === "--max-monthly-budget-usd") {
      maxMonthlyBudgetUsd = Number(args[++i] ?? String(DEFAULT_MONTHLY_TRENDING_BUDGET_USD));
    } else if (arg === "--dry-run") {
      dryRun = true;
    } else if (arg === "-h" || arg === "--help") {
      usage();
      process.exit(0);
    } else {
      console.error(`Unknown argument: ${arg}`);
      usage();
      process.exit(2);
    }
  }

  if (!explicitMode && rawCities.trim().length > 0) {
    mode = "manual";
  }

  if (!Number.isFinite(limitPerPlatform) || limitPerPlatform < 1 || limitPerPlatform > 20) {
    console.error("--limit must be between 1 and 20");
    process.exit(2);
  }
  if (!Number.isFinite(maxBudgetPerCityUsd) || maxBudgetPerCityUsd <= 0 || maxBudgetPerCityUsd > MAX_TOTAL_BUDGET_USD) {
    console.error(`--max-budget-per-city-usd must be between 0 and ${MAX_TOTAL_BUDGET_USD}`);
    process.exit(2);
  }
  if (!Number.isFinite(maxTotalBudgetUsd) || maxTotalBudgetUsd <= 0 || maxTotalBudgetUsd > MAX_TOTAL_BUDGET_USD) {
    console.error(`--max-total-budget-usd must be between 0 and ${MAX_TOTAL_BUDGET_USD}`);
    process.exit(2);
  }
  if (
    !Number.isFinite(maxMonthlyBudgetUsd) ||
    maxMonthlyBudgetUsd <= 0 ||
    maxMonthlyBudgetUsd > HARD_MAX_MONTHLY_TRENDING_BUDGET_USD
  ) {
    console.error(
      `--max-monthly-budget-usd must be between 0 and ${HARD_MAX_MONTHLY_TRENDING_BUDGET_USD}`,
    );
    process.exit(2);
  }

  const databaseUrl = process.env.DATABASE_URL?.trim();
  if (!dryRun && !databaseUrl) {
    console.error("DATABASE_URL is required unless --dry-run is passed");
    process.exit(2);
  }
  if (!dryRun && !hasSocialSourceCredentials(process.env)) {
    console.error("TREG_TOKEN or MONID_API_KEY is required unless --dry-run is passed");
    process.exit(2);
  }

  const pool = databaseUrl ? createPgPool(databaseUrl) : null;
  const demandStore = pool ? new PgTrendingCityDemandStore(pool) : null;
  const organicStore = pool ? new PgOrganicCrowdTrendingStore(pool) : null;

  try {
    const now = new Date();
    // Run free ($0) Layer 1 organic crowd trending refresh before Layer 2 city selection
    // so cities already saturated by user saves automatically skip paid Monid scraping.
    const organicRefreshReceipt =
      !dryRun && organicStore
        ? await organicStore.refreshSnapshot(now, { allowMissingTable: true })
        : null;
    const monthSpentUsd = demandStore
      ? await demandStore.getCurrentMonthSpentUsd(now, { allowMissingTable: dryRun })
      : 0;
    const remainingMonthlyBudgetUsd = Number(
      Math.max(0, maxMonthlyBudgetUsd - monthSpentUsd).toFixed(4),
    );
    const effectiveRunBudgetUsd = Number(
      Math.min(maxTotalBudgetUsd, remainingMonthlyBudgetUsd).toFixed(4),
    );

    let selectedEntries: {
      slug: string;
      jurisdiction?: RegionJurisdiction;
      source: "active_demand" | "cold_start_seed" | "manual";
      priorityScore?: number;
      viewportHits7d?: number;
      organicSaves7d?: number;
    }[] = [];
    let autoPlan: AutoRefreshSelectionPlan | null = null;

    if (mode === "auto") {
      const demandRows = demandStore ? await demandStore.listActiveCityDemand(now) : [];
      autoPlan = selectCitiesForAutoRefresh({
        demandRows,
        seedCities: DEFAULT_WEEKLY_TRENDING_CITIES,
        monthSpentUsd,
        monthlyBudgetUsd: maxMonthlyBudgetUsd,
        runBudgetUsd: maxTotalBudgetUsd,
        perCityBudgetUsd: maxBudgetPerCityUsd,
        maxCities: MAX_CITIES_PER_RUN,
        now,
      });
      selectedEntries = autoPlan.selected.map((item) => ({
        slug: item.citySlug,
        jurisdiction: item.jurisdiction,
        source: item.source,
        priorityScore: item.priorityScore,
        viewportHits7d: item.viewportHits7d,
        organicSaves7d: item.organicSaves7d,
      }));
    } else {
      const manualInput = rawCities.trim() || DEFAULT_WEEKLY_TRENDING_CITIES.join(",");
      const cities = Array.from(
        new Set(
          manualInput
            .split(",")
            .map((c) => c.trim().toLowerCase())
            .filter(Boolean),
        ),
      );
      if (cities.length === 0 || cities.length > MAX_CITIES_PER_RUN) {
        console.error(`--cities must specify 1..${MAX_CITIES_PER_RUN} valid city slugs`);
        process.exit(2);
      }
      selectedEntries = cities.map((slug) => {
        const normalized = normalizeCityIdentity(slug);
        return {
          slug: normalized?.slug ?? slug,
          jurisdiction: normalized?.jurisdiction,
          source: "manual" as const,
        };
      });
    }

    const presets = selectedEntries.map((entry) => ({
      entry,
      preset: resolveCityPreset(
        entry.slug,
        entry.jurisdiction ? { jurisdiction: entry.jurisdiction } : {},
      ),
    }));
    const plannedTotalCapUsd = Number(
      Math.min(effectiveRunBudgetUsd, maxBudgetPerCityUsd * presets.length).toFixed(2),
    );

    if (dryRun) {
      const plan = presets.map(({ entry, preset }) => {
        const routing = regionalSocialRouting(preset.jurisdiction);
        return {
          city: preset.slug,
          display_name: preset.displayName,
          jurisdiction: preset.jurisdiction,
          selection_source: entry.source,
          priority_score: entry.priorityScore ?? null,
          viewport_hits_7d: entry.viewportHits7d ?? null,
          organic_saves_7d: entry.organicSaves7d ?? null,
          platforms: routing.monidSearchPlatforms,
          queries: preset.defaultQueries,
          budget_cap_usd: maxBudgetPerCityUsd,
        };
      });
      console.log(
        JSON.stringify(
          {
            mode: "dry_run",
            selection_mode: mode,
            schedule_cadence: "weekly_14d_decay",
            cities_count: plan.length,
            limit_per_platform: limitPerPlatform,
            month_spent_usd: monthSpentUsd,
            max_monthly_budget_usd: maxMonthlyBudgetUsd,
            remaining_monthly_budget_usd: remainingMonthlyBudgetUsd,
            max_total_budget_usd: plannedTotalCapUsd,
            monthly_budget_exhausted: effectiveRunBudgetUsd + 1e-6 < maxBudgetPerCityUsd,
            skipped_cities: autoPlan?.skipped ?? [],
            ...(() => {
              const social = describeSocialSourceConfig(process.env);
              return {
                social_source_provider: social.provider,
                treg_token_configured: social.tregConfigured,
                monid_api_key_configured: social.monidConfigured,
              };
            })(),
            database_url_configured: Boolean(databaseUrl),
            google_places_api_key_configured: Boolean(process.env.GOOGLE_PLACES_API_KEY?.trim()),
            amap_api_key_configured: Boolean(
              process.env.AMAP_WEB_SERVICE_KEY?.trim() ||
                process.env.AMAP_API_KEY?.trim() ||
                process.env.AMAP_INTERNATIONAL_WEB_SERVICE_KEY?.trim() ||
                process.env.AMAP_INTERNATIONAL_API_KEY?.trim(),
            ),
            cities: plan,
          },
          null,
          2,
        ),
      );
      return;
    }

    if (!pool || !demandStore) {
      throw new Error("Database pool unavailable for live run");
    }

    if (effectiveRunBudgetUsd + 1e-6 < maxBudgetPerCityUsd || presets.length === 0) {
      console.log(
        JSON.stringify(
          {
            mode: "skipped",
            selection_mode: mode,
            month_spent_usd: monthSpentUsd,
            max_monthly_budget_usd: maxMonthlyBudgetUsd,
            remaining_monthly_budget_usd: remainingMonthlyBudgetUsd,
            monthly_budget_exhausted: effectiveRunBudgetUsd + 1e-6 < maxBudgetPerCityUsd,
            cities_total: 0,
            skipped_cities: autoPlan?.skipped ?? [],
          },
          null,
          2,
        ),
      );
      return;
    }

    const receipts: CityRefreshReceipt[] = [];
    let remainingBudgetUsd = effectiveRunBudgetUsd;
    let totalPlacesUpserted = 0;
    let totalVerifiedLinksUpserted = 0;
    const store = new PgCanonicalSocialPlacesStore(pool);

    for (const { entry, preset } of presets) {
      const groundingError = missingGroundingKeyReason(preset.jurisdiction, process.env);
      if (groundingError) {
        await demandStore.recordRefreshRun({
          citySlug: preset.slug,
          jurisdiction: preset.jurisdiction,
          mode,
          status: "skipped_grounding",
          estimatedUsd: 0,
          placesUpserted: 0,
          verifiedLinksUpserted: 0,
          errorMessage: groundingError,
        });
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          source: entry.source,
          status: "skipped_grounding",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: 0,
          error: groundingError,
        });
        continue;
      }

      const cityCapUsd = Number(Math.min(maxBudgetPerCityUsd, remainingBudgetUsd).toFixed(4));
      if (cityCapUsd + 1e-6 < Math.min(0.05, maxBudgetPerCityUsd)) {
        await demandStore.recordRefreshRun({
          citySlug: preset.slug,
          jurisdiction: preset.jurisdiction,
          mode,
          status: "skipped_budget",
          estimatedUsd: 0,
          placesUpserted: 0,
          verifiedLinksUpserted: 0,
          errorMessage: "Monthly or run budget cap exhausted",
        });
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          source: entry.source,
          status: "skipped_budget",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: 0,
          error: "Monthly or run budget cap exhausted",
        });
        break;
      }

      const client = createMonidClientFromEnv(process.env, {
        maxBudgetMicros: Math.round(cityCapUsd * 1_000_000),
      });
      if (!client) {
        throw new Error("TREG_TOKEN / MONID_API_KEY disappeared during run");
      }

      // Atomically reserve the city's monthly budget slot in PostgreSQL under an advisory
      // lock BEFORE making any paid Monid request so overlapping runs or crashes cannot
      // exceed --max-monthly-budget-usd.
      const reservation = await demandStore.reserveCityBudgetSlot({
        citySlug: preset.slug,
        jurisdiction: preset.jurisdiction,
        mode,
        cityCapUsd,
        monthlyBudgetUsd: maxMonthlyBudgetUsd,
        now: new Date(),
      });
      if (!reservation.reserved || !reservation.runId) {
        await demandStore.recordRefreshRun({
          citySlug: preset.slug,
          jurisdiction: preset.jurisdiction,
          mode,
          status: "skipped_budget",
          estimatedUsd: 0,
          placesUpserted: 0,
          verifiedLinksUpserted: 0,
          errorMessage: `Monthly budget cap ($${maxMonthlyBudgetUsd}) reached (spent=$${reservation.monthSpentUsd})`,
        });
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          source: entry.source,
          status: "skipped_budget",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: 0,
          error: `Monthly budget cap ($${maxMonthlyBudgetUsd}) reached`,
        });
        break;
      }
      remainingBudgetUsd = Number(Math.max(0, remainingBudgetUsd - cityCapUsd).toFixed(4));

      try {
        const { pack } = await ingestCityFromMonid({
          citySlug: preset.slug,
          cityName: preset.displayName,
          jurisdiction: preset.jurisdiction,
          queries: preset.defaultQueries,
          limitPerPlatform,
          client,
        });
        const validatedPack = parseCanonicalSocialPlacePack(pack);
        await store.importPack(pool, validatedPack);
        const verifiedLinks = validatedPack.social_links.filter(
          (l) => l.trust_tier !== "quarantine" && l.anti_shill_flags.length === 0,
        ).length;
        totalPlacesUpserted += validatedPack.places.length;
        totalVerifiedLinksUpserted += verifiedLinks;

        await demandStore.finalizeReservedRefreshRun({
          runId: reservation.runId,
          citySlug: preset.slug,
          jurisdiction: preset.jurisdiction,
          status: "applied",
          placesUpserted: validatedPack.places.length,
          verifiedLinksUpserted: verifiedLinks,
        });
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          source: entry.source,
          status: "applied",
          places_ingested: validatedPack.places.length,
          verified_links_ingested: verifiedLinks,
          estimated_budget_cap_usd: cityCapUsd,
        });
      } catch (err) {
        const errorMessage = err instanceof Error ? err.message : String(err);
        await demandStore.finalizeReservedRefreshRun({
          runId: reservation.runId,
          citySlug: preset.slug,
          jurisdiction: preset.jurisdiction,
          status: "failed",
          placesUpserted: 0,
          verifiedLinksUpserted: 0,
          errorMessage,
        });
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          source: entry.source,
          status: "failed",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: cityCapUsd,
          error: errorMessage,
        });
      }
    }

    const failedCount = receipts.filter((r) => r.status === "failed").length;
    const appliedCount = receipts.filter((r) => r.status === "applied").length;
    console.log(
      JSON.stringify(
        {
          mode: "applied",
          selection_mode: mode,
          layer1_organic_refresh: organicRefreshReceipt,
          month_spent_before_usd: monthSpentUsd,
          max_monthly_budget_usd: maxMonthlyBudgetUsd,
          cities_total: receipts.length,
          cities_succeeded: appliedCount,
          cities_failed: failedCount,
          total_places_upserted: totalPlacesUpserted,
          total_verified_links_upserted: totalVerifiedLinksUpserted,
          receipts,
        },
        null,
        2,
      ),
    );
    if (receipts.length > 0 && appliedCount === 0 && failedCount > 0) {
      process.exit(1);
    }
  } finally {
    if (pool) {
      await pool.end();
    }
  }
}

await main();
