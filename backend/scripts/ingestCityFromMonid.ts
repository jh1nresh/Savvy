#!/usr/bin/env tsx
import { readFile, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  REGION_JURISDICTIONS,
  type RegionJurisdiction,
} from "../src/canonicalSocialPlaces.js";
import {
  createMonidClientFromEnv,
  describeSocialSourceConfig,
  regionalSocialRouting,
} from "../src/monidSocialSource.js";
import {
  ingestCityFromMonid,
  resolveCityPreset,
} from "../src/monidCityIngestion.js";

function usage(): void {
  console.error(
    "Usage: tsx scripts/ingestCityFromMonid.ts --city <slug> [--city-name <name>] [--jurisdiction CN_MAINLAND|TW|HK_MO|GLOBAL] [--query <q>] [--limit <n>] [--max-budget-usd <usd>] [--out <pack.json>] [--dry-run]",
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
        if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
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

async function main(): Promise<void> {
  await loadLocalEnvIfPresent();
  const args = process.argv.slice(2);
  let city = "";
  let cityName: string | undefined;
  let jurisdiction: RegionJurisdiction | undefined;
  let query: string | undefined;
  let limit = 10;
  let maxBudgetUsd = 0.5;
  let outPath = "";
  let dryRun = false;

  for (let i = 0; i < args.length; i += 1) {
    const arg = args[i];
    if (arg === "--city") {
      city = args[++i] ?? "";
    } else if (arg === "--city-name") {
      cityName = args[++i];
    } else if (arg === "--jurisdiction") {
      const value = args[++i] as RegionJurisdiction;
      if (!REGION_JURISDICTIONS.includes(value)) {
        console.error(`Invalid jurisdiction: ${value}`);
        process.exit(2);
      }
      jurisdiction = value;
    } else if (arg === "--query") {
      query = args[++i];
    } else if (arg === "--limit") {
      limit = Number(args[++i] ?? "10");
    } else if (arg === "--max-budget-usd") {
      maxBudgetUsd = Number(args[++i] ?? "0.5");
    } else if (arg === "--out") {
      outPath = args[++i] ?? "";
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

  if (!city) {
    usage();
    process.exit(2);
  }
  if (!Number.isFinite(limit) || limit < 1 || limit > 25) {
    console.error("--limit must be between 1 and 25");
    process.exit(2);
  }
  if (!Number.isFinite(maxBudgetUsd) || maxBudgetUsd <= 0 || maxBudgetUsd > 25) {
    console.error("--max-budget-usd must be between 0 and 25");
    process.exit(2);
  }

  const preset = resolveCityPreset(city, { cityName, jurisdiction });
  const routing = regionalSocialRouting(preset.jurisdiction);
  const queries = query?.trim() ? [query.trim()] : preset.defaultQueries;

  if (dryRun) {
    console.log(
      JSON.stringify(
        {
          mode: "dry_run",
          city: preset.slug,
          city_name: preset.displayName,
          jurisdiction: preset.jurisdiction,
          primary_platforms: routing.primaryPlatforms,
          monid_search_platforms: routing.monidSearchPlatforms,
          grounding_provider: routing.groundingProvider,
          queries,
          limit_per_platform: limit,
          max_budget_usd: maxBudgetUsd,
          ...(() => {
            const social = describeSocialSourceConfig(process.env);
            return {
              social_source_provider: social.provider,
              treg_token_configured: social.tregConfigured,
              monid_api_key_configured: social.monidConfigured,
            };
          })(),
          amap_key_configured: Boolean(
            process.env.AMAP_INTERNATIONAL_WEB_SERVICE_KEY?.trim() ||
              process.env.AMAP_INTERNATIONAL_API_KEY?.trim() ||
              process.env.AMAP_WEB_SERVICE_KEY?.trim() ||
              process.env.AMAP_API_KEY?.trim(),
          ),
        },
        null,
        2,
      ),
    );
    return;
  }

  const client = createMonidClientFromEnv(process.env, {
    maxBudgetMicros: Math.round(maxBudgetUsd * 1_000_000),
  });
  if (!client) {
    console.error("TREG_TOKEN or MONID_API_KEY is required unless --dry-run is passed");
    process.exit(2);
  }

  const { pack, summary } = await ingestCityFromMonid({
    citySlug: preset.slug,
    cityName: preset.displayName,
    jurisdiction: preset.jurisdiction,
    queries,
    limitPerPlatform: limit,
    client,
  });

  if (outPath) {
    const resolvedOut = resolve(outPath);
    await writeFile(resolvedOut, `${JSON.stringify(pack, null, 2)}\n`, "utf8");
    console.log(
      JSON.stringify(
        {
          mode: "written",
          out_path: resolvedOut,
          summary,
          monid_calls: client.totalCalls,
          monid_spent_usd: Number((client.totalSpentMicros / 1_000_000).toFixed(6)),
        },
        null,
        2,
      ),
    );
  } else {
    console.log(JSON.stringify(pack, null, 2));
  }
}

await main();
