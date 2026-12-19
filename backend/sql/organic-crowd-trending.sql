-- Apply after schema.sql and link-place-intelligence.sql, separately authorized. Never run on boot.
-- Atomic and additive; enables RLS and revokes PUBLIC grants on all new tables.
-- Layer 1 free global organic crowd trending table with DB-enforced k-anonymity (distinct_savers_14d >= 3)
-- and zero PII (no user_id, notes, private URLs, or personal media).
begin;

create table if not exists place_organic_trending (
  venue_key text primary key
    check (venue_key ~ '^(?:svp|gp|amap)_[A-Za-z0-9_-]{3,128}$'),
  savvy_place_id text
    check (savvy_place_id is null or savvy_place_id ~ '^svp_[a-z0-9]+(?:_[a-z0-9]+)+$'),
  google_place_id text,
  amap_id text,
  canonical_name text not null
    check (btrim(canonical_name) <> ''),
  category text not null
    check (category in (
      'restaurant',
      'cafe',
      'dessert',
      'bar',
      'night_market',
      'attraction',
      'hotel',
      'shopping',
      'street_walk',
      'other'
    )),
  city_slug text not null
    check (city_slug ~ '^[a-z0-9_-]{2,48}$'),
  address text,
  region_jurisdiction text not null default 'GLOBAL'
    check (region_jurisdiction in ('CN_MAINLAND', 'TW', 'HK_MO', 'GLOBAL')),
  wgs84_lat double precision not null
    check (wgs84_lat between -90 and 90),
  wgs84_lng double precision not null
    check (wgs84_lng between -180 and 180),
  distinct_savers_14d integer not null
    check (distinct_savers_14d >= 3),
  distinct_visitors_14d integer not null default 0
    check (distinct_visitors_14d >= 0),
  platform_breakdown jsonb not null default '{}'::jsonb
    check (jsonb_typeof(platform_breakdown) = 'object'),
  decayed_save_score double precision not null
    check (decayed_save_score > 0),
  latest_saved_at timestamptz not null,
  refreshed_at timestamptz not null default now()
);

alter table place_organic_trending enable row level security;
revoke all privileges on table place_organic_trending from public;

create index if not exists idx_place_organic_trending_wgs84
  on place_organic_trending(wgs84_lat, wgs84_lng, decayed_save_score desc);
create index if not exists idx_place_organic_trending_city_score
  on place_organic_trending(city_slug, decayed_save_score desc);
create index if not exists idx_place_organic_trending_latest
  on place_organic_trending(latest_saved_at desc);

commit;
