#!/usr/bin/env tsx
import { readFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";
import {
  PgCanonicalSocialPlacesStore,
  parseCanonicalSocialPlacePack,
} from "../src/canonicalSocialPlaces.js";
import {
  createMonidClientFromEnv,
  regionalSocialRouting,
} from "../src/monidSocialSource.js";
import {
  ingestCityFromMonid,
  resolveCityPreset,
} from "../src/monidCityIngestion.js";

const { Pool } = pg;

export const DEFAULT_WEEKLY_TRENDING_CITIES = [
  "taipei",
  "tokyo",
  "seoul",
  "hong_kong",
  "osaka",
  "shanghai",
] as const;

export const MAX_TOTAL_BUDGET_USD = 5.0;
export const MAX_CITIES_PER_RUN = 12;

function usage(): void {
  console.error(
    "Usage: tsx scripts/refreshWeeklyTrendingCities.ts [--cities taipei,tokyo,seoul] [--limit <1..20>] [--max-budget-per-city-usd <usd>] [--max-total-budget-usd <usd>] [--dry-run]",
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
  status: "dry_run" | "applied" | "failed";
  places_ingested: number;
  verified_links_ingested: number;
  estimated_budget_cap_usd: number;
  error?: string;
}

async function main(): Promise<void> {
  await loadLocalEnvIfPresent();
  const args = process.argv.slice(2);
  let rawCities = DEFAULT_WEEKLY_TRENDING_CITIES.join(",");
  let limitPerPlatform = 8;
  let maxBudgetPerCityUsd = 0.35;
  let maxTotalBudgetUsd = 2.5;
  let dryRun = false;

  for (let i = 0; i < args.length; i += 1) {
    const arg = args[i];
    if (arg === "--cities") {
      rawCities = args[++i] ?? "";
    } else if (arg === "--limit") {
      limitPerPlatform = Number(args[++i] ?? "8");
    } else if (arg === "--max-budget-per-city-usd") {
      maxBudgetPerCityUsd = Number(args[++i] ?? "0.35");
    } else if (arg === "--max-total-budget-usd") {
      maxTotalBudgetUsd = Number(args[++i] ?? "2.5");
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

  const cities = Array.from(
    new Set(
      rawCities
        .split(",")
        .map((c) => c.trim().toLowerCase())
        .filter(Boolean),
    ),
  );
  if (cities.length === 0 || cities.length > MAX_CITIES_PER_RUN) {
    console.error(`--cities must specify 1..${MAX_CITIES_PER_RUN} valid city slugs`);
    process.exit(2);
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

  const presets = cities.map((slug) => resolveCityPreset(slug));
  const plannedTotalCapUsd = Number(
    Math.min(maxTotalBudgetUsd, maxBudgetPerCityUsd * presets.length).toFixed(2),
  );

  if (dryRun) {
    const plan = presets.map((preset) => {
      const routing = regionalSocialRouting(preset.jurisdiction);
      return {
        city: preset.slug,
        display_name: preset.displayName,
        jurisdiction: preset.jurisdiction,
        platforms: routing.monidSearchPlatforms,
        queries: preset.defaultQueries,
        budget_cap_usd: maxBudgetPerCityUsd,
      };
    });
    console.log(
      JSON.stringify(
        {
          mode: "dry_run",
          schedule_cadence: "weekly_14d_decay",
          cities_count: plan.length,
          limit_per_platform: limitPerPlatform,
          max_total_budget_usd: plannedTotalCapUsd,
          monid_api_key_configured: Boolean(process.env.MONID_API_KEY?.trim()),
          database_url_configured: Boolean(process.env.DATABASE_URL?.trim()),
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

  const databaseUrl = process.env.DATABASE_URL?.trim();
  if (!databaseUrl) {
    console.error("DATABASE_URL is required unless --dry-run is passed");
    process.exit(2);
  }
  if (!process.env.MONID_API_KEY?.trim()) {
    console.error("MONID_API_KEY is required unless --dry-run is passed");
    process.exit(2);
  }

  const pool = new Pool({
    connectionString: databaseUrl,
    options: "-c search_path=public",
    ssl:
      databaseUrl.includes("localhost") || databaseUrl.includes("127.0.0.1")
        ? undefined
        : { rejectUnauthorized: false },
  });

  const receipts: CityRefreshReceipt[] = [];
  let remainingBudgetUsd = maxTotalBudgetUsd;
  let totalPlacesUpserted = 0;
  let totalVerifiedLinksUpserted = 0;

  try {
    const store = new PgCanonicalSocialPlacesStore(pool);
    for (const preset of presets) {
      const groundingError = missingGroundingKeyReason(preset.jurisdiction, process.env);
      if (groundingError) {
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          status: "failed",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: 0,
          error: groundingError,
        });
        continue;
      }

      const cityCapUsd = Number(Math.min(maxBudgetPerCityUsd, remainingBudgetUsd).toFixed(4));
      if (cityCapUsd <= 0.01) {
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          status: "failed",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: 0,
          error: "Total weekly budget cap exhausted",
        });
        break;
      }

      const client = createMonidClientFromEnv(process.env, {
        maxBudgetMicros: Math.round(cityCapUsd * 1_000_000),
      });
      if (!client) {
        throw new Error("MONID_API_KEY disappeared during run");
      }

      // Reserve the city's budget allocation BEFORE invoking Monid so failed ingestion
      // or DB import attempts still count against --max-total-budget-usd.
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

        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          status: "applied",
          places_ingested: validatedPack.places.length,
          verified_links_ingested: verifiedLinks,
          estimated_budget_cap_usd: cityCapUsd,
        });
      } catch (err) {
        receipts.push({
          city: preset.slug,
          jurisdiction: preset.jurisdiction,
          status: "failed",
          places_ingested: 0,
          verified_links_ingested: 0,
          estimated_budget_cap_usd: cityCapUsd,
          error: err instanceof Error ? err.message : String(err),
        });
      }
    }
  } finally {
    await pool.end();
  }

  const failedCount = receipts.filter((r) => r.status === "failed").length;
  console.log(
    JSON.stringify(
      {
        mode: "applied",
        cities_total: receipts.length,
        cities_succeeded: receipts.length - failedCount,
        cities_failed: failedCount,
        total_places_upserted: totalPlacesUpserted,
        total_verified_links_upserted: totalVerifiedLinksUpserted,
        receipts,
      },
      null,
      2,
    ),
  );
  if (failedCount === receipts.length) {
    process.exit(1);
  }
}

await main();
