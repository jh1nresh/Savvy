-- Apply after schema.sql, separately authorized. Never run on boot.
-- Atomic and additive; enables RLS and revokes PUBLIC grants on all new tables.
-- Zero-PII Layer 2 active-city demand tracking and monthly hard-budget ledger
-- for automated cross-platform trending refreshes.
begin;

create table if not exists trending_city_demand (
  city_slug text primary key
    check (city_slug ~ '^[a-z0-9_-]{2,48}$'),
  region_jurisdiction text not null default 'GLOBAL'
    check (region_jurisdiction in ('CN_MAINLAND', 'TW', 'HK_MO', 'GLOBAL')),
  viewport_hits_7d integer not null default 0
    check (viewport_hits_7d >= 0),
  organic_saves_7d integer not null default 0
    check (organic_saves_7d >= 0),
  window_started_at timestamptz not null default now(),
  last_demand_at timestamptz not null default now(),
  last_refreshed_at timestamptz,
  last_failed_at timestamptz,
  consecutive_failures integer not null default 0
    check (consecutive_failures >= 0),
  updated_at timestamptz not null default now()
);

alter table trending_city_demand enable row level security;
revoke all privileges on table trending_city_demand from public;

alter table trending_city_demand add column if not exists last_failed_at timestamptz;

create index if not exists idx_trending_city_demand_activity
  on trending_city_demand(last_demand_at desc, last_refreshed_at asc nulls first);

create table if not exists trending_refresh_runs (
  run_id text primary key
    check (run_id ~ '^trr_[a-z0-9_-]{8,64}$'),
  city_slug text not null
    check (city_slug ~ '^[a-z0-9_-]{2,48}$'),
  region_jurisdiction text not null
    check (region_jurisdiction in ('CN_MAINLAND', 'TW', 'HK_MO', 'GLOBAL')),
  mode text not null
    check (mode in ('auto', 'manual', 'dry_run')),
  status text not null
    check (status in ('reserved', 'applied', 'failed', 'skipped_budget', 'skipped_grounding')),
  estimated_usd double precision not null default 0
    check (estimated_usd >= 0 and estimated_usd <= 10),
  places_upserted integer not null default 0
    check (places_upserted >= 0),
  verified_links_upserted integer not null default 0
    check (verified_links_upserted >= 0),
  error_message text,
  created_at timestamptz not null default now()
);

alter table trending_refresh_runs enable row level security;
revoke all privileges on table trending_refresh_runs from public;

create index if not exists idx_trending_refresh_runs_created_status
  on trending_refresh_runs(created_at desc, status);
create index if not exists idx_trending_refresh_runs_city_created
  on trending_refresh_runs(city_slug, created_at desc);

commit;
