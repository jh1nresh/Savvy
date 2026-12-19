#!/usr/bin/env tsx
import pg from "pg";
import {
  DEFAULT_K_ANONYMITY_MIN_SAVERS,
  PgOrganicCrowdTrendingStore,
} from "../src/organicCrowdTrending.js";

const { Pool } = pg;

async function main(): Promise<void> {
  const args = process.argv.slice(2);
  let minSavers = DEFAULT_K_ANONYMITY_MIN_SAVERS;
  let dryRun = false;

  for (let i = 0; i < args.length; i += 1) {
    if (args[i] === "--min-savers") {
      minSavers = Number(args[++i] ?? String(DEFAULT_K_ANONYMITY_MIN_SAVERS));
    } else if (args[i] === "--dry-run") {
      dryRun = true;
    }
  }

  const databaseUrl = process.env.DATABASE_URL?.trim();
  if (dryRun || !databaseUrl) {
    console.log(
      JSON.stringify(
        {
          mode: "dry_run",
          cost_usd: 0,
          min_savers_k_anonymity: Math.max(3, Math.floor(minSavers || 3)),
          database_url_configured: Boolean(databaseUrl),
        },
        null,
        2,
      ),
    );
    return;
  }

  const pool = new Pool({
    connectionString: databaseUrl,
    options: "-c search_path=public",
    ssl:
      databaseUrl.includes("localhost") || databaseUrl.includes("127.0.0.1")
        ? undefined
        : { rejectUnauthorized: false },
  });

  try {
    const store = new PgOrganicCrowdTrendingStore(pool);
    const result = await store.refreshSnapshot(new Date(), { minSavers });
    console.log(
      JSON.stringify(
        {
          mode: "applied",
          cost_usd: 0,
          min_savers_k_anonymity: Math.max(3, Math.floor(minSavers || 3)),
          ...result,
        },
        null,
        2,
      ),
    );
  } finally {
    await pool.end();
  }
}

await main();
