-- Fresh empty database only. Re-applying to an existing install also needs
-- the same transactional stop-on-error flags so a refused privacy guard
-- cannot leave tables committed with unsafe grants:
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -1 -c "set search_path to public" -f backend/sql/schema.sql
-- Pin DDL to the runtime schema. Tests set save.privacy_schema; production
-- defaults to public so a leftover $user schema cannot steal current_schema().
select set_config(
  'search_path',
  coalesce(nullif(current_setting('save.privacy_schema', true), ''), 'public'),
  false
);
do $fresh_schema_privacy_guard$
declare
    target_schema text := coalesce(nullif(current_setting('save.privacy_schema', true), ''), 'public');
    managed_tables text[] := array[
        'agent_capabilities',
        'agent_decisions',
        'agent_tool_calls',
        'ai_usage_events',
        'analysis_captures',
        'analysis_recovery_runs',
        'analysis_sessions',
        'analysis_usage_events',
        'candidate_extraction_inputs',
        'canonical_place_aliases',
        'canonical_places',
        'captures',
        'claim_usage_receipts',
        'clearing_block_items',
        'clearing_blocks',
        'collection_places',
        'collections',
        'credit_ledger',
        'daily_ai_quota_usage',
        'device_push_tokens',
        'editorial_canonical_places',
        'editorial_place_social_links',
        'evidence_items',
        'extraction_cache_epochs',
        'follows',
        'friend_rating_saves',
        'friend_restaurant_ratings',
        'friend_share_events',
        'ig_bot_links',
        'list_item_votes',
        'list_items',
        'list_members',
        'list_share_codes',
        'lists',
        'memory_preferences',
        'pending_subscription_notifications',
        'place_candidates',
        'place_claims',
        'place_identity_feedback',
        'place_organic_trending',
        'place_signal_state',
        'place_social_links',
        'place_social_signals',
        'place_visibility',
        'places',
        'profiles',
        'public_url_extraction_cache',
        'recommendation_analysis_receipts',
        'recommendation_items',
        'recommendation_outcomes',
        'recommendation_sets',
        'related_place_source_packs',
        'semantic_extraction_cache',
        'sendblue_conversation_state',
        'sendblue_reviews',
        'sendblue_saved_places',
        'sendblue_sllr_buyers',
        'sendblue_sllr_notified_runs',
        'sendblue_user_locations',
        'sendblue_verified_visits',
        'share_extension_analyses',
        'share_extension_async_jobs',
        'share_extension_sessions',
        'shared_place_links',
        'source_artifacts',
        'subscription_entitlements',
        'trending_city_demand',
        'trending_refresh_runs',
        'trip_stops',
        'trips',
        'user_channels',
        'user_decisions',
        'work_orders',
        'workflow_receipts',
        'workflow_reputation_snapshots',
        'workflow_runs',
        'workflow_steps'
    ];
begin
    -- Same current-user default and membership checks as the privacy boundary
    -- below, before any DDL. MEMBER covers INHERIT (USAGE) and SET-able
    -- NOINHERIT memberships. Implicit predefined data/maintenance roles and
    -- SUPERUSER/BYPASSRLS also survive REVOKE and ordinary RLS. Existing-table
    -- and owned-sequence checks inspect only the managed allowlist so unrelated
    -- tables cannot block a documented re-apply. Direct PUBLIC/anon/
    -- authenticated sequence defaults are revoked later; inherited sequence
    -- grants are refused here. Inherited or foreign-grantor schema CREATE is
    -- refused here; direct PUBLIC CREATE is revoked in the privacy boundary.
    -- Inherited or foreign-grantor database CREATE is refused here too.
    -- A fresh empty schema has none. psql without -1 commits each statement.
    if exists (
        select 1 from pg_roles browser
        where browser.rolname in ('anon', 'authenticated')
          and (
              pg_has_role(browser.oid, current_user::regrole, 'MEMBER')
              or exists (
                  select 1 from pg_roles privileged
                  where (
                      privileged.rolsuper
                      or privileged.rolbypassrls
                      or privileged.rolname in ('pg_read_all_data', 'pg_write_all_data', 'pg_maintain')
                  )
                    and pg_has_role(browser.oid, privileged.oid, 'MEMBER')
              )
          )
    ) then
        raise exception 'Browser role membership reaches a backend owner or privileged role; separate authorized remediation required';
    end if;
    if exists (
        select 1 from pg_default_acl d
        cross join lateral aclexplode(d.defaclacl) a
        where d.defaclrole = current_user::regrole
          and d.defaclnamespace = 0 and d.defaclobjtype = 'r'
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  join pg_roles granted on granted.oid = a.grantee
                  where browser.rolname in ('anon', 'authenticated')
                    and pg_has_role(browser.oid, granted.oid, 'MEMBER')
              )
          )
    ) then
        raise exception 'Global default table grants to browser roles require separate authorized remediation';
    end if;
    if exists (
        select 1 from pg_default_acl d
        cross join lateral aclexplode(d.defaclacl) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where d.defaclrole = current_user::regrole
          and d.defaclnamespace = current_schema()::regnamespace
          and d.defaclobjtype = 'r'
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) or exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) or exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_roles owner on owner.oid = c.relowner
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where browser.oid <> owner.oid
          and pg_has_role(browser.oid, owner.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role table grants inherited through role membership require separate authorized remediation';
    end if;
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_roles owner on owner.oid = c.relowner
        where owner.rolname in ('anon', 'authenticated')
    ) then
        raise exception 'Managed table ownership by a browser role requires separate authorized remediation';
    end if;
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_attribute col on col.attrelid = c.oid
        cross join lateral aclexplode(col.attacl) a
        where col.attnum > 0 and not col.attisdropped
          and col.attacl is not null
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  join pg_roles granted on granted.oid = a.grantee
                  where browser.rolname in ('anon', 'authenticated')
                    and pg_has_role(browser.oid, granted.oid, 'MEMBER')
              )
          )
    ) then
        raise exception 'Browser-role column grants require separate authorized remediation';
    end if;
    -- Owner REVOKE cannot remove privileges granted by another role. A
    -- delegated GRANT OPTION holder can grant TRUNCATE to PUBLIC/anon/
    -- authenticated; those entries survive and bypass RLS.
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
        where a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role table grants issued by another grantor require separate authorized remediation';
    end if;
    if exists (
        select 1 from pg_default_acl d
        cross join lateral aclexplode(d.defaclacl) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where d.defaclrole = current_user::regrole
          and d.defaclobjtype = 'S'
          and (d.defaclnamespace = 0 or d.defaclnamespace = current_schema()::regnamespace)
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) or exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_depend dep on dep.refobjid = c.oid
          and dep.classid = 'pg_class'::regclass
          and dep.refclassid = 'pg_class'::regclass
          and dep.deptype in ('a', 'i')
        join pg_class s on s.oid = dep.objid and s.relkind = 'S'
        cross join lateral aclexplode(s.relacl) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where s.relacl is not null
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role sequence grants inherited through role membership require separate authorized remediation';
    end if;
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_depend dep on dep.refobjid = c.oid
          and dep.classid = 'pg_class'::regclass
          and dep.refclassid = 'pg_class'::regclass
          and dep.deptype in ('a', 'i')
        join pg_class s on s.oid = dep.objid and s.relkind = 'S'
        cross join lateral aclexplode(coalesce(s.relacl, acldefault('S', s.relowner))) a
        where a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role sequence grants issued by another grantor require separate authorized remediation';
    end if;
    if exists (
        select 1
        from pg_namespace n
        cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where n.oid = target_schema::regnamespace
          and a.privilege_type = 'CREATE'
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role schema CREATE grants inherited through role membership require separate authorized remediation';
    end if;
    if exists (
        select 1
        from pg_namespace n
        cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
        where n.oid = target_schema::regnamespace
          and a.privilege_type = 'CREATE'
          and a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role schema CREATE grants issued by another grantor require separate authorized remediation';
    end if;
    if exists (
        select 1
        from pg_database d
        cross join lateral aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where d.datname = current_database()
          and a.privilege_type = 'CREATE'
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role database CREATE grants inherited through role membership require separate authorized remediation';
    end if;
    if exists (
        select 1
        from pg_database d
        cross join lateral aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) a
        where d.datname = current_database()
          and a.privilege_type = 'CREATE'
          and a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role database CREATE grants issued by another grantor require separate authorized remediation';
    end if;
end $fresh_schema_privacy_guard$;

create extension if not exists pgcrypto;

create table if not exists profiles (
    id text primary key,
    display_name text not null default '',
    email text,
    avatar_url text,
    is_premium boolean not null default false,
    instagram_id text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

alter table profiles add column if not exists handle text;
alter table profiles add column if not exists referral_code text;
alter table profiles add column if not exists trusted_guide_count integer not null default 0;
alter table profiles add column if not exists ai_planning_credits integer not null default 0;
alter table profiles add column if not exists profile_stamp_unlocked_at timestamptz;
alter table profiles add column if not exists privy_user_id text;

create unique index if not exists idx_profiles_handle on profiles(lower(handle)) where handle is not null;
create unique index if not exists idx_profiles_referral_code on profiles(referral_code) where referral_code is not null;
create unique index if not exists idx_profiles_privy_user_id on profiles(privy_user_id) where privy_user_id is not null;

-- User-facing usage telemetry is intentionally separate from credit_ledger.
-- This table stores bounded operational metadata only: never prompts, model
-- output, source URLs, place names, or private notes.
create table if not exists ai_usage_events (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    operation text not null,
    provider text not null,
    model text not null,
    outcome text not null,
    units integer not null default 0,
    upstream_status integer,
    latency_ms integer not null default 0,
    input_tokens integer,
    output_tokens integer,
    total_tokens integer,
    created_at timestamptz not null default now(),
    constraint ai_usage_events_operation_check check (operation in ('gemini_generate_content')),
    constraint ai_usage_events_provider_check check (provider in ('google_gemini')),
    constraint ai_usage_events_outcome_check check (
        outcome in ('success', 'upstream_failure', 'transport_failure', 'invalid_response')
    ),
    constraint ai_usage_events_units_check check (units between 0 and 1),
    constraint ai_usage_events_latency_check check (latency_ms >= 0),
    constraint ai_usage_events_token_counts_check check (
        coalesce(input_tokens, 0) >= 0
        and coalesce(output_tokens, 0) >= 0
        and coalesce(total_tokens, 0) >= 0
    )
);

create index if not exists idx_ai_usage_events_user_created
    on ai_usage_events(user_id, created_at desc);

create table if not exists daily_ai_quota_usage (
    user_id text references profiles(id) on delete cascade not null,
    utc_day date not null,
    used_count integer not null default 0,
    updated_at timestamptz not null default now(),
    primary key (user_id, utc_day),
    constraint daily_ai_quota_usage_count_check check (used_count >= 0)
);

create table if not exists places (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    name text not null,
    address text not null default '',
    city text,
    latitude double precision not null,
    longitude double precision not null,
    google_place_id text,
    category text not null default 'food',
    status text not null default 'wantToGo',
    rating double precision,
    note text,
    source_url text,
    source_platform text not null default 'other',
    coordinate_system text not null default 'WGS84',
    location_provider text,
    provider_place_id text,
    provider_map_url text,
    source_image_url text,
    business_photo_urls text[] default '{}',
    extracted_dishes text[] default '{}',
    price_range text,
    recommender text,
    google_rating double precision,
    google_price_level integer,
    opening_hours text,
    origin_shared_place_link_id uuid,
    memory_meta jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_places_user_id on places(user_id);
create index if not exists idx_places_user_created_id on places(user_id, created_at, id);
create index if not exists idx_places_category on places(category);
create index if not exists idx_places_lat_lng on places(latitude, longitude);
create index if not exists idx_places_status on places(user_id, status);
create index if not exists idx_places_fts on places
    using gin(to_tsvector('english', coalesce(name, '') || ' ' || coalesce(address, '')));

alter table places add column if not exists city text;
alter table places add column if not exists coordinate_system text not null default 'WGS84';
alter table places add column if not exists location_provider text;
alter table places add column if not exists provider_place_id text;
alter table places add column if not exists provider_map_url text;
alter table places add column if not exists business_photo_urls text[] default '{}';
alter table places add column if not exists origin_shared_place_link_id uuid;
alter table places add column if not exists memory_meta jsonb;
alter table places drop constraint if exists places_coordinate_system_check;
alter table places add constraint places_coordinate_system_check
    check (coordinate_system in ('WGS84', 'GCJ-02', 'BD-09'));
alter table places drop constraint if exists places_location_provider_check;
alter table places add constraint places_location_provider_check
    check (location_provider is null or location_provider in ('apple_maps', 'google_places', 'amap', 'baidu'));
alter table places drop constraint if exists places_memory_meta_object;
alter table places add constraint places_memory_meta_object
    check (memory_meta is null or jsonb_typeof(memory_meta) = 'object');
create index if not exists idx_places_user_city on places(user_id, city);
-- Non-destructively reconcile any pre-existing duplicate (user_id, google_place_id)
-- rows on legacy backend DBs before enforcing the partial unique index: keep the
-- earliest row's google_place_id and clear later duplicates' google_place_id so no
-- saved row or FK-linked rating/note/visit is deleted by ON DELETE CASCADE.
with ranked_google_places as (
    select id,
           row_number() over (
               partition by user_id, google_place_id
               order by created_at, id
           ) as rn
    from places
    where google_place_id is not null and google_place_id <> ''
)
update places p
set google_place_id = null
from ranked_google_places r
where p.id = r.id and r.rn > 1;
create unique index if not exists places_user_google_place_id_unique
    on places(user_id, google_place_id)
    where google_place_id is not null and google_place_id <> '';

-- One current owner-private discovery receipt per saved place. Re-searching
-- replaces the row so storage growth remains bounded by the user's place count.
create unique index if not exists idx_places_id_user_id on places(id, user_id);

create table if not exists related_place_source_packs (
    place_id uuid primary key,
    user_id text not null,
    pack jsonb not null,
    fetched_at timestamptz not null,
    requested_platforms text[] not null,
    max_results_per_platform integer not null,
    query_set text[] not null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint related_place_source_packs_owner_fk
        foreign key (place_id, user_id) references places(id, user_id) on delete cascade,
    constraint related_place_source_packs_pack_check check (jsonb_typeof(pack) = 'object'),
    constraint related_place_source_packs_platforms_check check (cardinality(requested_platforms) between 1 and 7),
    constraint related_place_source_packs_result_limit_check check (max_results_per_platform between 1 and 5)
);

create index if not exists idx_related_place_source_packs_user
    on related_place_source_packs(user_id, fetched_at desc);

create table if not exists follows (
    id uuid primary key default gen_random_uuid(),
    follower_id text references profiles(id) on delete cascade not null,
    following_id text references profiles(id) on delete cascade not null,
    lens text not null default 'friends',
    source text not null default 'manual',
    referral_code text,
    created_at timestamptz not null default now(),
    constraint follows_unique_pair unique (follower_id, following_id),
    constraint follows_not_self check (follower_id <> following_id),
    constraint follows_lens_check check (lens in ('forYou', 'friends', 'trending')),
    constraint follows_source_check check (source in ('manual', 'referral', 'app_clip_handoff'))
);

create index if not exists idx_follows_follower on follows(follower_id, created_at desc);
create index if not exists idx_follows_following on follows(following_id, created_at desc);

create table if not exists place_visibility (
    place_id uuid primary key references places(id) on delete cascade,
    user_id text references profiles(id) on delete cascade not null,
    visibility text not null default 'private',
    allow_friend_signal boolean not null default false,
    allow_trending_signal boolean not null default false,
    published_at timestamptz,
    updated_at timestamptz not null default now(),
    constraint place_visibility_value_check check (visibility in ('private', 'friends', 'public_link', 'public_guide'))
);

create index if not exists idx_place_visibility_user on place_visibility(user_id, visibility);
create index if not exists idx_place_visibility_signal on place_visibility(visibility, allow_friend_signal, allow_trending_signal);

create table if not exists place_social_signals (
    id uuid primary key default gen_random_uuid(),
    place_id uuid references places(id) on delete cascade not null,
    viewer_user_id text references profiles(id) on delete cascade,
    actor_user_id text references profiles(id) on delete cascade,
    signal_type text not null,
    lens text not null default 'forYou',
    friend_count integer not null default 0,
    save_count integer not null default 0,
    trending_score double precision not null default 0,
    category_rank integer,
    source_label text not null default '',
    referrer_id text references profiles(id) on delete set null,
    referral_code text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint place_social_signals_type_check check (signal_type in ('friend_saved', 'trending', 'referral_guide')),
    constraint place_social_signals_lens_check check (lens in ('forYou', 'friends', 'trending')),
    constraint place_social_signals_score_check check (trending_score >= 0)
);

create index if not exists idx_place_social_signals_viewer on place_social_signals(viewer_user_id, lens, created_at desc);
create index if not exists idx_place_social_signals_place on place_social_signals(place_id, signal_type);
create index if not exists idx_place_social_signals_trending on place_social_signals(lens, trending_score desc);

create table if not exists trips (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    name text not null,
    city text not null default '',
    start_date date,
    end_date date,
    is_optimized boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_trips_user_id on trips(user_id);

create table if not exists trip_stops (
    id uuid primary key default gen_random_uuid(),
    trip_id uuid references trips(id) on delete cascade not null,
    place_id uuid references places(id) on delete set null,
    place_name text not null,
    day integer not null default 1,
    order_index integer not null default 0,
    start_time text,
    duration integer,
    note text,
    created_at timestamptz not null default now()
);

create index if not exists idx_trip_stops_trip_id on trip_stops(trip_id);

create table if not exists captures (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    source_type text not null default 'url',
    source_url text,
    raw_text text,
    title text,
    source_resolution jsonb,
    status text not null default 'review',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint captures_source_type_check check (source_type in ('url', 'note', 'screenshot', 'video', 'file', 'manual')),
    constraint captures_status_check check (status in ('review', 'investigating', 'resolved', 'archived')),
    constraint captures_source_resolution_check check (
        source_resolution is null or (
            jsonb_typeof(source_resolution) = 'object'
            and source_resolution ?& array['original_url', 'resolved_url', 'redirect_chain', 'status']
            and jsonb_typeof(source_resolution -> 'original_url') = 'string'
            and jsonb_typeof(source_resolution -> 'resolved_url') = 'string'
            and jsonb_typeof(source_resolution -> 'redirect_chain') = 'array'
            and source_resolution ->> 'status' in ('resolved', 'blocked_login', 'expired', 'opaque_unresolved')
        )
    )
);

create index if not exists idx_captures_user_id on captures(user_id, created_at desc);
create index if not exists idx_captures_status on captures(user_id, status);
alter table captures add column if not exists source_resolution jsonb;
do $$
begin
    if not exists (
        select 1
        from pg_constraint
        where conname = 'captures_source_resolution_check'
          and conrelid = 'captures'::regclass
    ) then
        alter table captures add constraint captures_source_resolution_check check (
            source_resolution is null or (
                jsonb_typeof(source_resolution) = 'object'
                and source_resolution ?& array['original_url', 'resolved_url', 'redirect_chain', 'status']
                and jsonb_typeof(source_resolution -> 'original_url') = 'string'
                and jsonb_typeof(source_resolution -> 'resolved_url') = 'string'
                and jsonb_typeof(source_resolution -> 'redirect_chain') = 'array'
                and source_resolution ->> 'status' in ('resolved', 'blocked_login', 'expired', 'opaque_unresolved')
            )
        );
    end if;
end $$;

create table if not exists place_candidates (
    id uuid primary key default gen_random_uuid(),
    capture_id uuid references captures(id) on delete cascade not null,
    place_id uuid references places(id) on delete set null,
    name text not null,
    address text not null default '',
    city text not null default '',
    latitude double precision,
    longitude double precision,
    evidence jsonb not null default '[]'::jsonb,
    confidence double precision not null default 0,
    missing_info text[] not null default '{}',
    status text not null default 'review',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint place_candidates_confidence_check check (confidence >= 0 and confidence <= 1),
    constraint place_candidates_status_check check (status in ('review', 'confirmed', 'rejected', 'saved', 'needs_more_evidence'))
);

create index if not exists idx_place_candidates_capture_id on place_candidates(capture_id);
create index if not exists idx_place_candidates_status on place_candidates(status);

alter table place_candidates drop constraint if exists place_candidates_status_check;
alter table place_candidates add constraint place_candidates_status_check check (
    status in ('review', 'confirmed', 'rejected', 'saved', 'needs_more_evidence', 'source_only')
);

create table if not exists place_claims (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    place_id uuid references places(id) on delete cascade not null,
    claim_type text not null,
    claim text not null,
    idempotency_key text,
    agent_usable_summary text not null default '',
    author_type text not null default 'self',
    author_public_handle text,
    author_relationship text not null default 'self',
    proof_level text not null default 'source_backed',
    evidence_refs text[] not null default '{}',
    visibility text not null default 'private',
    confidence double precision not null default 0.5,
    context jsonb not null default '{}'::jsonb,
    ratings jsonb not null default '{}'::jsonb,
    observed_at timestamptz,
    expires_or_stale_after timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint place_claims_proof_level_check check (
        proof_level in (
            'source_backed',
            'user_confirmed_place',
            'visited_self_reported',
            'friend_verified',
            'receipt_backed',
            'merchant_confirmed',
            'network_reputation'
        )
    ),
    constraint place_claims_visibility_check check (
        visibility in ('private', 'link_shared', 'public', 'permissioned', 'paid')
    ),
    constraint place_claims_confidence_check check (confidence >= 0 and confidence <= 1)
);

alter table place_claims add column if not exists idempotency_key text;
alter table place_claims drop constraint if exists place_claims_experience_review_check;
alter table place_claims add constraint place_claims_experience_review_check check (
    claim_type <> 'experience_review' or (
        proof_level = 'visited_self_reported'
        and visibility = 'private'
        and author_type = 'self'
        and author_relationship = 'self'
        and author_public_handle is null
        and observed_at is not null
        and idempotency_key is not null
        and coalesce(context->>'occasion', '') in ('general', 'solo', 'date', 'friends', 'work', 'travel')
        and coalesce(ratings->>'would_return', '') in ('yes', 'no', 'unsure')
    )
);

create index if not exists idx_place_claims_user_place on place_claims(user_id, place_id, created_at desc);
create index if not exists idx_place_claims_proof on place_claims(user_id, proof_level);
create index if not exists idx_place_claims_type on place_claims(user_id, claim_type);
create index if not exists idx_place_claims_visibility on place_claims(user_id, visibility);
create unique index if not exists idx_place_claims_experience_idempotency
    on place_claims(user_id, place_id, idempotency_key)
    where claim_type = 'experience_review' and idempotency_key is not null;

create table if not exists claim_usage_receipts (
    id uuid primary key default gen_random_uuid(),
    claim_id uuid references place_claims(id) on delete cascade not null,
    place_id uuid references places(id) on delete cascade not null,
    consumer_agent_id text not null default 'unknown_agent',
    consumer_user_id text references profiles(id) on delete set null,
    action text not null,
    outcome text not null default 'unknown',
    created_at timestamptz not null default now(),
    constraint claim_usage_receipts_action_check check (
        action in ('recommended_to_user', 'cited', 'saved_to_vault', 'adapted_collection')
    ),
    constraint claim_usage_receipts_outcome_check check (outcome in ('accepted', 'rejected', 'unknown'))
);

create index if not exists idx_claim_usage_receipts_claim on claim_usage_receipts(claim_id, created_at desc);
create index if not exists idx_claim_usage_receipts_place on claim_usage_receipts(place_id, created_at desc);
create index if not exists idx_claim_usage_receipts_agent on claim_usage_receipts(consumer_agent_id, created_at desc);

create table if not exists recommendation_analysis_receipts (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    product text not null default 'save',
    receipt_type text not null default 'recommendation_analysis',
    agent_id text not null,
    capability text not null,
    input_hash text not null,
    output_hash text not null,
    private_payload_ref text not null,
    private_payload jsonb not null default '{}'::jsonb,
    public_summary jsonb not null default '{}'::jsonb,
    preference_signals text[] not null default '{}',
    evaluator_verdict text not null,
    settlement_state text not null,
    created_at timestamptz not null default now(),
    constraint recommendation_analysis_receipts_product_check check (product = 'save'),
    constraint recommendation_analysis_receipts_type_check check (receipt_type = 'recommendation_analysis'),
    constraint recommendation_analysis_receipts_verdict_check check (
        evaluator_verdict in ('pass', 'partial', 'fail', 'manual_review')
    ),
    constraint recommendation_analysis_receipts_settlement_check check (
        settlement_state in ('not_settled', 'pending', 'settled', 'refunded', 'manual_review')
    )
);

create unique index if not exists idx_recommendation_analysis_receipts_ref
    on recommendation_analysis_receipts(private_payload_ref);
create index if not exists idx_recommendation_analysis_receipts_user
    on recommendation_analysis_receipts(user_id, created_at desc);
create index if not exists idx_recommendation_analysis_receipts_hashes
    on recommendation_analysis_receipts(input_hash, output_hash);

-- Explicit preference memory is separate from saved places and request-local
-- taste signals. Removed/corrected rows remain tombstones for sync/audit.
create table if not exists memory_preferences (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    preference_type text not null,
    normalized_value text not null,
    context text not null default 'general',
    polarity text not null,
    source text not null,
    evidence_refs text[] not null default '{}',
    evidence_count integer not null default 0,
    confidence double precision not null default 1,
    status text not null,
    corrected_from_id uuid references memory_preferences(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint memory_preferences_polarity_check check (polarity in ('like', 'dislike', 'constraint')),
    constraint memory_preferences_source_check check (source in ('explicit', 'inferred')),
    constraint memory_preferences_status_check check (status in ('proposed', 'active', 'corrected', 'removed')),
    constraint memory_preferences_confidence_check check (confidence >= 0 and confidence <= 1),
    constraint memory_preferences_evidence_count_check check (evidence_count >= 0)
);
create index if not exists idx_memory_preferences_user_status
    on memory_preferences(user_id, status, updated_at desc);

-- Outcomes reference opaque records and versions; private queries/notes/source
-- payloads are deliberately excluded and no preference mutation is triggered.
create table if not exists recommendation_outcomes (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    recommendation_id text not null,
    labels text[] not null,
    label_source text not null,
    candidate_ids uuid[] not null default '{}',
    place_ids uuid[] not null default '{}',
    memory_refs text[] not null default '{}',
    evidence_refs text[] not null default '{}',
    correction_class text,
    receipt_ref text,
    model_version text,
    retrieval_version text,
    created_at timestamptz not null default now(),
    constraint recommendation_outcomes_label_source_check check (
        label_source in ('explicit_user', 'evaluator', 'deterministic_outcome')
    ),
    constraint recommendation_outcomes_labels_check check (cardinality(labels) > 0)
);
create index if not exists idx_recommendation_outcomes_user_created
    on recommendation_outcomes(user_id, created_at desc);

create table if not exists agent_decisions (
    id uuid primary key default gen_random_uuid(),
    candidate_id uuid references place_candidates(id) on delete cascade not null,
    action text not null,
    reason text,
    created_at timestamptz not null default now(),
    constraint agent_decisions_action_check check (action in ('confirmed', 'rejected', 'saved_place', 'added_to_trip', 'needs_more_evidence'))
);

create index if not exists idx_agent_decisions_candidate_id on agent_decisions(candidate_id);

create table if not exists agent_capabilities (
    id text primary key,
    agent_family text not null,
    vertical text not null,
    action text not null,
    description text not null default '',
    risk_level text not null default 'read',
    input_schema jsonb not null default '{}'::jsonb,
    output_schema jsonb not null default '{}'::jsonb,
    enabled boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint agent_capabilities_family_check check (agent_family in ('R8', 'SLR', 'BYR', 'NEG', 'VFY')),
    constraint agent_capabilities_risk_check check (risk_level in ('read', 'quote', 'hold', 'purchase')),
    constraint agent_capabilities_action_unique unique (agent_family, vertical, action)
);

create index if not exists idx_agent_capabilities_family on agent_capabilities(agent_family, vertical);
create index if not exists idx_agent_capabilities_enabled on agent_capabilities(enabled);

create table if not exists recommendation_sets (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    capture_id uuid references captures(id) on delete set null,
    prompt text not null default '',
    summary text not null default '',
    context jsonb not null default '{}'::jsonb,
    status text not null default 'draft',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint recommendation_sets_status_check check (status in ('draft', 'review', 'accepted', 'archived'))
);

create index if not exists idx_recommendation_sets_user_id on recommendation_sets(user_id, created_at desc);
create index if not exists idx_recommendation_sets_capture_id on recommendation_sets(capture_id);

create table if not exists recommendation_items (
    id uuid primary key default gen_random_uuid(),
    recommendation_set_id uuid references recommendation_sets(id) on delete cascade not null,
    place_candidate_id uuid references place_candidates(id) on delete set null,
    place_id uuid references places(id) on delete set null,
    rank integer not null default 0,
    title text not null,
    rationale text not null default '',
    r8_score double precision,
    slr_status text not null default 'not_checked',
    evidence jsonb not null default '[]'::jsonb,
    created_at timestamptz not null default now(),
    constraint recommendation_items_r8_score_check check (r8_score is null or (r8_score >= 0 and r8_score <= 1)),
    constraint recommendation_items_slr_status_check check (slr_status in ('not_checked', 'available', 'unavailable', 'needs_handoff', 'error'))
);

create index if not exists idx_recommendation_items_set_id on recommendation_items(recommendation_set_id, rank);
create index if not exists idx_recommendation_items_candidate_id on recommendation_items(place_candidate_id);

create table if not exists agent_tool_calls (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    capability_id text references agent_capabilities(id) on delete restrict not null,
    capture_id uuid references captures(id) on delete set null,
    recommendation_set_id uuid references recommendation_sets(id) on delete set null,
    input jsonb not null default '{}'::jsonb,
    output jsonb,
    status text not null default 'pending',
    error text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint agent_tool_calls_status_check check (status in ('pending', 'running', 'succeeded', 'failed', 'cancelled'))
);

create index if not exists idx_agent_tool_calls_user_id on agent_tool_calls(user_id, created_at desc);
create index if not exists idx_agent_tool_calls_capability_id on agent_tool_calls(capability_id);
create index if not exists idx_agent_tool_calls_recommendation_set_id on agent_tool_calls(recommendation_set_id);

create table if not exists shared_place_links (
    id uuid primary key default gen_random_uuid(),
    code text not null unique,
    user_id text references profiles(id) on delete cascade not null,
    source_place_id uuid references places(id) on delete set null,
    sender_display_name text,
    sender_handle text,
    source_verified_at timestamptz,
    note_consent_version integer,
    payload jsonb not null,
    expires_at timestamptz default (now() + interval '30 days'),
    created_at timestamptz not null default now(),
    constraint shared_place_links_code_check check (code ~ '^[A-Za-z0-9_-]{6,32}$')
);

alter table shared_place_links
    alter column expires_at set default (now() + interval '30 days');

alter table shared_place_links
    add column if not exists sender_display_name text;
alter table shared_place_links
    add column if not exists sender_handle text;
alter table shared_place_links
    add column if not exists source_verified_at timestamptz;

do $$
begin
    if not exists (
        select 1
        from information_schema.columns
        where table_schema = current_schema()
          and table_name = 'shared_place_links'
          and column_name = 'note_consent_version'
    ) then
        alter table shared_place_links add column note_consent_version integer;
        update shared_place_links set payload = payload - 'note';
    end if;
end
$$;

update shared_place_links
set payload = payload - 'note'
where note_consent_version is null
  and payload ? 'note';

do $$
begin
    if not exists (
        select 1
        from pg_constraint
        where conname = 'shared_place_links_note_consent_check'
          and conrelid = 'shared_place_links'::regclass
    ) then
        alter table shared_place_links
            add constraint shared_place_links_note_consent_check check (
                note_consent_version is null or note_consent_version = 1
            );
    end if;
end
$$;

update shared_place_links
set expires_at = created_at + interval '30 days'
where expires_at is null
   or expires_at <= created_at
   or expires_at > created_at + interval '30 days';

alter table shared_place_links
    alter column expires_at set not null;

do $$
begin
    if not exists (
        select 1
        from pg_constraint
        where conname = 'shared_place_links_expiry_check'
          and conrelid = 'shared_place_links'::regclass
    ) then
        alter table shared_place_links
            add constraint shared_place_links_expiry_check check (
                expires_at > created_at
                and expires_at <= created_at + interval '30 days'
            );
    end if;
end
$$;

create index if not exists idx_shared_place_links_user_id on shared_place_links(user_id, created_at desc);
create index if not exists idx_shared_place_links_source_place_id on shared_place_links(source_place_id);

do $$
begin
    if not exists (
        select 1
        from pg_constraint
        where conname = 'places_origin_shared_place_link_id_fkey'
          and conrelid = 'places'::regclass
    ) then
        alter table places
            add constraint places_origin_shared_place_link_id_fkey
            foreign key (origin_shared_place_link_id)
            references shared_place_links(id)
            on delete set null;
    end if;
end
$$;

create unique index if not exists idx_places_user_origin_shared_place_link_unique
    on places(user_id, origin_shared_place_link_id)
    where origin_shared_place_link_id is not null;

create table if not exists friend_share_events (
    id uuid primary key default gen_random_uuid(),
    shared_place_link_id uuid references shared_place_links(id) on delete cascade not null,
    sender_user_id text references profiles(id) on delete cascade not null,
    recipient_user_id text references profiles(id) on delete set null,
    recipient_place_id uuid references places(id) on delete set null,
    event_type text not null,
    surface text not null,
    reason_code text,
    created_at timestamptz not null default now(),
    constraint friend_share_events_type_check check (event_type in (
        'friend_share_link_created',
        'friend_share_receipt_opened',
        'friend_share_save_tapped',
        'friend_share_saved',
        'friend_share_duplicate_blocked',
        'friend_share_open_failed'
    )),
    constraint friend_share_events_surface_check check (surface in ('server', 'web', 'ios', 'app_clip')),
    constraint friend_share_events_terminal_surface_check check (
        event_type not in ('friend_share_saved', 'friend_share_duplicate_blocked')
        or surface = 'server'
    ),
    constraint friend_share_events_reason_check check (
        (event_type = 'friend_share_open_failed' and reason_code in (
            'expired',
            'malformed_payload',
            'network_error',
            'server_error',
            'unsupported_route',
            'unknown'
        ))
        or (event_type <> 'friend_share_open_failed' and reason_code is null)
    )
);

alter table friend_share_events
    add column if not exists recipient_place_id uuid references places(id) on delete set null;

create index if not exists idx_friend_share_events_link on friend_share_events(shared_place_link_id, created_at desc);
create index if not exists idx_friend_share_events_sender on friend_share_events(sender_user_id, created_at desc);
create index if not exists idx_friend_share_events_recipient on friend_share_events(recipient_user_id, created_at desc)
    where recipient_user_id is not null;
create unique index if not exists idx_friend_share_events_terminal_receipt_unique
    on friend_share_events(shared_place_link_id, recipient_user_id, recipient_place_id)
    where recipient_user_id is not null
      and recipient_place_id is not null
      and event_type in ('friend_share_saved', 'friend_share_duplicate_blocked');

create unique index if not exists idx_friend_share_events_recipient_client_unique
    on friend_share_events(
        shared_place_link_id,
        recipient_user_id,
        event_type,
        surface,
        coalesce(reason_code, '')
    )
    where recipient_user_id is not null
      and event_type in (
          'friend_share_receipt_opened',
          'friend_share_save_tapped',
          'friend_share_open_failed'
      );

create unique index if not exists idx_friend_share_events_public_open_unique
    on friend_share_events(shared_place_link_id, surface)
    where recipient_user_id is null
      and event_type = 'friend_share_receipt_opened';

create unique index if not exists idx_friend_share_events_public_failure_unique
    on friend_share_events(shared_place_link_id, surface, reason_code)
    where recipient_user_id is null
      and event_type = 'friend_share_open_failed';

create table if not exists work_orders (
    id uuid primary key default gen_random_uuid(),
    workflow_id text not null,
    listing_id text not null,
    user_id text references profiles(id) on delete cascade not null,
    intent text not null,
    input_type text not null default 'url',
    input_ref text,
    source_url text,
    evaluator_policy_id text not null,
    settlement_mode text not null,
    budget_policy jsonb not null default '{}'::jsonb,
    status text not null default 'queued',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint work_orders_status_check check (status in ('queued', 'running', 'completed', 'failed', 'needs_review', 'cancelled'))
);

create index if not exists idx_work_orders_user_id on work_orders(user_id, created_at desc);
create index if not exists idx_work_orders_listing on work_orders(listing_id, status, created_at desc);

create table if not exists workflow_runs (
    id uuid primary key default gen_random_uuid(),
    work_order_id uuid references work_orders(id) on delete set null,
    workflow_id text not null,
    listing_id text not null,
    user_id text references profiles(id) on delete cascade not null,
    source_url text,
    source_type text not null default 'url',
    status text not null default 'queued',
    result_type text,
    confidence double precision,
    evidence_tier text not null default 'none',
    result_evidence_refs text[] not null default '{}',
    result_candidate_refs text[] not null default '{}',
    current_attempt_no integer not null default 1,
    credit_reserved integer not null default 1,
    credit_settlement text not null default 'pending',
    receipt_id uuid,
    created_at timestamptz not null default now(),
    completed_at timestamptz,
    updated_at timestamptz not null default now(),
    constraint workflow_runs_status_check check (status in ('queued', 'running', 'completed', 'failed', 'needs_review')),
    constraint workflow_runs_result_type_check check (result_type is null or result_type in ('confirmed_map_stamp', 'review_candidate', 'source_only_clue', 'technical_failure')),
    constraint workflow_runs_evidence_tier_check check (evidence_tier in ('none', 'weak', 'likely', 'confirmed')),
    constraint workflow_runs_confidence_check check (confidence is null or (confidence >= 0 and confidence <= 1)),
    constraint workflow_runs_attempt_check check (current_attempt_no > 0),
    constraint workflow_runs_credit_reserved_check check (credit_reserved > 0),
    constraint workflow_runs_credit_settlement_check check (credit_settlement in ('pending', 'consumed', 'refunded', 'partial'))
);

create index if not exists idx_workflow_runs_user_id on workflow_runs(user_id, created_at desc);
create index if not exists idx_workflow_runs_listing on workflow_runs(listing_id, status, created_at desc);
alter table workflow_runs add column if not exists work_order_id uuid references work_orders(id) on delete set null;
alter table workflow_runs add column if not exists current_attempt_no integer not null default 1;
do $$
begin
    if not exists (
        select 1 from pg_constraint
        where conname = 'workflow_runs_attempt_check'
          and conrelid = 'workflow_runs'::regclass
    ) then
        alter table workflow_runs add constraint workflow_runs_attempt_check check (current_attempt_no > 0);
    end if;
end $$;
create index if not exists idx_workflow_runs_work_order_id on workflow_runs(work_order_id, created_at desc);

create table if not exists workflow_steps (
    id uuid primary key default gen_random_uuid(),
    run_id uuid references workflow_runs(id) on delete cascade not null,
    attempt_no integer not null default 1,
    step_key text not null,
    status text not null default 'queued',
    input jsonb not null default '{}'::jsonb,
    output jsonb not null default '{}'::jsonb,
    error text,
    error_code text,
    input_hash text,
    output_hash text,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    completed_at timestamptz,
    constraint workflow_steps_status_check check (status in ('queued', 'running', 'succeeded', 'failed', 'skipped'))
);

create index if not exists idx_workflow_steps_run_id on workflow_steps(run_id, created_at);
alter table workflow_steps add column if not exists attempt_no integer not null default 1;
alter table workflow_steps add column if not exists error_code text;
alter table workflow_steps add column if not exists input_hash text;
alter table workflow_steps add column if not exists output_hash text;
alter table workflow_steps add column if not exists metadata jsonb not null default '{}'::jsonb;
create unique index if not exists idx_workflow_steps_attempt_key on workflow_steps(run_id, attempt_no, step_key);

create table if not exists source_artifacts (
    id uuid primary key default gen_random_uuid(),
    run_id uuid references workflow_runs(id) on delete cascade not null,
    attempt_no integer not null default 1,
    artifact_type text not null,
    source_url text,
    storage_ref text,
    extracted_text text,
    content_hash text,
    privacy text not null default 'private',
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);

create index if not exists idx_source_artifacts_run_id on source_artifacts(run_id);
alter table source_artifacts add column if not exists attempt_no integer not null default 1;
alter table source_artifacts add column if not exists content_hash text;
alter table source_artifacts add column if not exists privacy text not null default 'private';

create table if not exists evidence_items (
    id uuid primary key default gen_random_uuid(),
    run_id uuid references workflow_runs(id) on delete cascade not null,
    attempt_no integer not null default 1,
    artifact_id uuid references source_artifacts(id) on delete set null,
    evidence_type text not null,
    summary text not null default '',
    payload jsonb not null default '{}'::jsonb,
    confidence double precision not null default 0,
    created_at timestamptz not null default now(),
    constraint evidence_items_confidence_check check (confidence >= 0 and confidence <= 1)
);

create index if not exists idx_evidence_items_run_id on evidence_items(run_id);
alter table evidence_items add column if not exists attempt_no integer not null default 1;

alter table place_candidates add column if not exists workflow_run_id uuid references workflow_runs(id) on delete set null;
create index if not exists idx_place_candidates_workflow_run_id on place_candidates(workflow_run_id);

create table if not exists user_decisions (
    id uuid primary key default gen_random_uuid(),
    run_id uuid references workflow_runs(id) on delete cascade not null,
    user_id text references profiles(id) on delete cascade not null,
    attempt_no integer not null default 1,
    candidate_id uuid references place_candidates(id) on delete set null,
    final_place_id uuid references places(id) on delete set null,
    action text not null,
    edited_payload jsonb not null default '{}'::jsonb,
    reason text,
    reason_code text,
    idempotency_key text not null,
    before_hash text,
    after_hash text,
    created_at timestamptz not null default now(),
    constraint user_decisions_action_check check (action in (
        'confirm', 'edit', 'reject', 'source_only', 'wrong_place', 'wrong_city',
        'wrong_branch', 'merge_existing', 'needs_more_evidence', 'investigate_more'
    ))
);

create index if not exists idx_user_decisions_run_id on user_decisions(run_id, created_at desc);
alter table user_decisions add column if not exists attempt_no integer not null default 1;
alter table user_decisions add column if not exists candidate_id uuid references place_candidates(id) on delete set null;
alter table user_decisions add column if not exists final_place_id uuid references places(id) on delete set null;
alter table user_decisions add column if not exists reason_code text;
alter table user_decisions add column if not exists idempotency_key text;
alter table user_decisions add column if not exists before_hash text;
alter table user_decisions add column if not exists after_hash text;
update user_decisions set idempotency_key = 'legacy:' || id::text where idempotency_key is null;
alter table user_decisions alter column idempotency_key set not null;
alter table user_decisions drop constraint if exists user_decisions_action_check;
update user_decisions set action = 'source_only' where action = 'save_source_only';
alter table user_decisions add constraint user_decisions_action_check check (action in (
    'confirm', 'edit', 'reject', 'source_only', 'wrong_place', 'wrong_city',
    'wrong_branch', 'merge_existing', 'needs_more_evidence', 'investigate_more'
));
create unique index if not exists idx_user_decisions_idempotency on user_decisions(run_id, idempotency_key);

create table if not exists workflow_receipts (
    id uuid primary key default gen_random_uuid(),
    run_id uuid references workflow_runs(id) on delete cascade not null,
    workflow_id text not null,
    workflow_version text not null default 'v0',
    operator_id text,
    requester_id text references profiles(id) on delete set null,
    receipt_type text not null default 'decision',
    attempt_no integer not null default 1,
    result_revision integer not null default 1,
    idempotency_key text not null,
    supersedes_receipt_id uuid references workflow_receipts(id) on delete set null,
    is_current boolean not null default true,
    failure_code text,
    failed_step text,
    retryable boolean,
    decision_id uuid references user_decisions(id) on delete set null,
    job_id text,
    agent_id text not null default 'SAV-E',
    model_provenance jsonb not null default '{}'::jsonb,
    model_provenance_bucket text not null default 'unknown',
    input_hash text,
    output_hash text,
    permission_snapshot jsonb not null default '{}'::jsonb,
    tool_trace_refs text[] not null default '{}',
    latency_ms integer,
    cost_estimate jsonb,
    failure_reason text,
    user_feedback_action text,
    quality_delta numeric not null default 0,
    reputation_delta numeric not null default 0,
    verdict text not null,
    settlement text not null,
    evaluator_summary text not null default '',
    evidence_refs text[] not null default '{}',
    candidate_refs text[] not null default '{}',
    receipt_hash text not null,
    anchor_status text not null default 'offchain',
    private_url text,
    privacy_validated boolean not null default false,
    created_at timestamptz not null default now(),
    constraint workflow_receipts_type_check check (receipt_type in ('analysis', 'decision')),
    constraint workflow_receipts_verdict_check check (verdict in ('pass', 'partial', 'fail', 'refund', 'dispute')),
    constraint workflow_receipts_settlement_check check (settlement in ('credit_consumed', 'credit_refunded', 'partial', 'manual_review')),
    constraint workflow_receipts_anchor_status_check check (anchor_status in ('offchain', 'batch_anchored', 'onchain')),
    constraint workflow_receipts_attempt_check check (attempt_no > 0 and result_revision > 0)
);

alter table workflow_receipts add column if not exists receipt_type text not null default 'decision';
alter table workflow_receipts add column if not exists attempt_no integer not null default 1;
alter table workflow_receipts add column if not exists result_revision integer not null default 1;
alter table workflow_receipts add column if not exists idempotency_key text;
alter table workflow_receipts add column if not exists supersedes_receipt_id uuid references workflow_receipts(id) on delete set null;
alter table workflow_receipts add column if not exists is_current boolean not null default true;
alter table workflow_receipts add column if not exists failure_code text;
alter table workflow_receipts add column if not exists failed_step text;
alter table workflow_receipts add column if not exists retryable boolean;
alter table workflow_receipts add column if not exists decision_id uuid references user_decisions(id) on delete set null;
alter table workflow_receipts add column if not exists workflow_version text not null default 'v0';
alter table workflow_receipts add column if not exists operator_id text;
alter table workflow_receipts add column if not exists requester_id text references profiles(id) on delete set null;
alter table workflow_receipts add column if not exists job_id text;
alter table workflow_receipts add column if not exists agent_id text not null default 'SAV-E';
alter table workflow_receipts add column if not exists model_provenance jsonb not null default '{}'::jsonb;
alter table workflow_receipts add column if not exists model_provenance_bucket text not null default 'unknown';
alter table workflow_receipts add column if not exists input_hash text;
alter table workflow_receipts add column if not exists output_hash text;
alter table workflow_receipts add column if not exists permission_snapshot jsonb not null default '{}'::jsonb;
alter table workflow_receipts add column if not exists tool_trace_refs text[] not null default '{}';
alter table workflow_receipts add column if not exists latency_ms integer;
alter table workflow_receipts add column if not exists cost_estimate jsonb;
alter table workflow_receipts add column if not exists failure_reason text;
alter table workflow_receipts add column if not exists user_feedback_action text;
alter table workflow_receipts add column if not exists quality_delta numeric not null default 0;
alter table workflow_receipts add column if not exists reputation_delta numeric not null default 0;
alter table workflow_receipts add column if not exists privacy_validated boolean not null default false;

update workflow_receipts set user_feedback_action = 'source_only'
where user_feedback_action = 'save_source_only';
update workflow_receipts set idempotency_key = 'legacy:' || id::text where idempotency_key is null;
alter table workflow_receipts alter column idempotency_key set not null;

with original_decode_failure_pairs as (
    select lr.run_id
    from workflow_receipts lr
    join workflow_runs r on r.id = lr.run_id
    where lr.receipt_type = 'analysis'
      and lr.idempotency_key like 'legacy:%'
      and lr.idempotency_key not like 'legacy:decode-failure-duplicate:%'
      and r.result_type = 'technical_failure'
      and r.credit_settlement = 'pending'
      and not exists (
          select 1
          from workflow_receipts current_generation
          where current_generation.run_id = lr.run_id
            and current_generation.receipt_type = 'analysis'
            and current_generation.idempotency_key not like 'legacy:%'
      )
    group by lr.run_id
    having count(*) = 2
       and count(*) filter (where lr.verdict in ('pass', 'partial')) = 1
       and count(*) filter (where lr.verdict in ('fail', 'refund')) = 1
       and max(lr.created_at) filter (where lr.verdict in ('pass', 'partial'))
           < max(lr.created_at) filter (where lr.verdict in ('fail', 'refund'))
)
update workflow_receipts wr
set idempotency_key = 'legacy:decode-failure-duplicate:' || wr.id::text
from original_decode_failure_pairs pair
where wr.run_id = pair.run_id
  and wr.receipt_type = 'analysis'
  and wr.verdict in ('fail', 'refund')
  and wr.idempotency_key like 'legacy:%';

with legacy_receipts as (
    select wr.*
    from workflow_receipts wr
    where wr.idempotency_key like 'legacy:%'
      and not exists (
          select 1
          from workflow_receipts current_generation
          where current_generation.run_id = wr.run_id
            and current_generation.receipt_type = wr.receipt_type
            and current_generation.idempotency_key not like 'legacy:%'
      )
), legacy_groups as (
    select
        lr.run_id,
        lr.receipt_type,
        (
            lr.receipt_type = 'analysis'
            and count(*) = 2
            and count(*) filter (where lr.verdict in ('pass', 'partial')) = 1
            and count(*) filter (where lr.verdict in ('fail', 'refund')) = 1
            and max(lr.created_at) filter (where lr.verdict in ('pass', 'partial'))
                < max(lr.created_at) filter (where lr.verdict in ('fail', 'refund'))
            and (
                count(*) filter (
                    where lr.idempotency_key like 'legacy:decode-failure-duplicate:%'
                ) = 1
                or (
                    r.credit_settlement = 'pending'
                    and r.result_type = 'technical_failure'
                )
                or (
                    r.credit_settlement = 'pending'
                    and r.result_type in ('review_candidate', 'source_only_clue')
                    and count(*) filter (
                        where lr.id = r.receipt_id
                          and lr.verdict in ('pass', 'partial')
                    ) = 1
                )
            )
        ) as decode_failure_pair
    from legacy_receipts lr
    join workflow_runs r on r.id = lr.run_id
    group by lr.run_id, lr.receipt_type, r.result_type, r.credit_settlement, r.receipt_id
), legacy_ranked_receipts as (
    select
        lr.id,
        row_number() over (
            partition by lr.run_id, lr.receipt_type
            order by
                case
                    when lg.decode_failure_pair and lr.verdict in ('pass', 'partial') then 0
                    when lg.decode_failure_pair then 1
                    else 0
                end,
                lr.created_at desc,
                lr.id desc
        ) as receipt_rank
    from legacy_receipts lr
    join legacy_groups lg on lg.run_id = lr.run_id and lg.receipt_type = lr.receipt_type
)
update workflow_receipts wr
set is_current = legacy_ranked_receipts.receipt_rank = 1
from legacy_ranked_receipts
where wr.id = legacy_ranked_receipts.id;

with repaired_analysis as (
    select wr.run_id, wr.id, wr.evidence_refs, wr.candidate_refs
    from workflow_receipts wr
    join workflow_runs r on r.id = wr.run_id
    where wr.receipt_type = 'analysis'
      and wr.is_current = true
      and wr.idempotency_key like 'legacy:%'
      and wr.verdict in ('pass', 'partial')
      and r.result_type = 'technical_failure'
      and r.credit_settlement = 'pending'
      and (
          select count(*)
          from workflow_receipts pair
          where pair.run_id = wr.run_id
            and pair.receipt_type = 'analysis'
            and pair.idempotency_key like 'legacy:%'
      ) = 2
      and not exists (
          select 1
          from workflow_receipts current_generation
          where current_generation.run_id = wr.run_id
            and current_generation.receipt_type = 'analysis'
            and current_generation.idempotency_key not like 'legacy:%'
      )
      and exists (
          select 1
          from workflow_receipts failed
          where failed.run_id = wr.run_id
            and failed.receipt_type = 'analysis'
            and failed.id <> wr.id
            and failed.idempotency_key like 'legacy:%'
            and failed.verdict in ('fail', 'refund')
            and failed.created_at > wr.created_at
      )
), repaired_runs as (
    update workflow_runs r
    set status = 'needs_review',
        result_type = case
            when cardinality(repaired_analysis.candidate_refs) > 0 then 'review_candidate'
            else 'source_only_clue'
        end,
        evidence_tier = case when r.evidence_tier = 'none' then 'weak' else r.evidence_tier end,
        result_evidence_refs = repaired_analysis.evidence_refs,
        result_candidate_refs = repaired_analysis.candidate_refs,
        receipt_id = repaired_analysis.id,
        completed_at = null
    from repaired_analysis
    where r.id = repaired_analysis.run_id
    returning r.work_order_id, r.user_id
)
update work_orders wo
set status = 'needs_review'
from repaired_runs
where wo.id = repaired_runs.work_order_id and wo.user_id = repaired_runs.user_id;

create unique index if not exists idx_workflow_receipts_hash on workflow_receipts(receipt_hash);
create index if not exists idx_workflow_receipts_run_id on workflow_receipts(run_id, created_at desc);
create unique index if not exists idx_workflow_receipts_idempotency on workflow_receipts(run_id, receipt_type, idempotency_key);
create unique index if not exists idx_workflow_receipts_current_analysis on workflow_receipts(run_id, attempt_no)
where receipt_type = 'analysis' and is_current;
create unique index if not exists idx_workflow_receipts_decision_id on workflow_receipts(decision_id)
where decision_id is not null;

do $$
begin
    if not exists (
        select 1 from pg_constraint
        where conname = 'workflow_receipts_attempt_check'
          and conrelid = 'workflow_receipts'::regclass
    ) then
        alter table workflow_receipts add constraint workflow_receipts_attempt_check check (
            attempt_no > 0 and result_revision > 0
        );
    end if;
    if not exists (select 1 from pg_constraint where conname = 'workflow_receipts_failure_code_check') then
        alter table workflow_receipts add constraint workflow_receipts_failure_code_check check (
            failure_code is null or failure_code in (
                'invalid_source', 'unsupported_source', 'source_fetch_failed', 'source_auth_blocked',
                'source_rate_limited', 'source_content_unavailable', 'extractor_failed',
                'model_provider_failed', 'model_timeout', 'model_invalid_output', 'map_lookup_failed',
                'candidate_persistence_failed', 'receipt_persistence_failed', 'configuration_missing',
                'internal_error'
            )
        );
    end if;
    if not exists (select 1 from pg_constraint where conname = 'workflow_receipts_failed_step_check') then
        alter table workflow_receipts add constraint workflow_receipts_failed_step_check check (
            failed_step is null or failed_step in (
                'validate_input', 'fetch_source', 'extract_source', 'classify_source',
                'recover_candidate', 'resolve_map_identity', 'persist_candidate',
                'write_receipt', 'settle_credit'
            )
        );
    end if;
end $$;

create table if not exists clearing_blocks (
    id uuid primary key default gen_random_uuid(),
    chain_namespace text not null,
    user_id text references profiles(id) on delete cascade,
    block_number bigint not null,
    previous_block_hash text,
    merkle_root text not null,
    receipt_count integer not null,
    block_hash text not null,
    signer_agent_id text not null default 'save-backend',
    anchor_status text not null default 'offchain',
    anchor_chain text,
    anchor_tx_hash text,
    created_at timestamptz not null default now(),
    constraint clearing_blocks_receipt_count_check check (receipt_count > 0),
    constraint clearing_blocks_anchor_status_check check (anchor_status in ('offchain', 'batch_anchored', 'onchain'))
);

create unique index if not exists idx_clearing_blocks_namespace_user_number on clearing_blocks(chain_namespace, (coalesce(user_id, '')), block_number);
create unique index if not exists idx_clearing_blocks_hash on clearing_blocks(block_hash);
create index if not exists idx_clearing_blocks_user_id on clearing_blocks(user_id, created_at desc);

create table if not exists clearing_block_items (
    id uuid primary key default gen_random_uuid(),
    block_id uuid references clearing_blocks(id) on delete cascade not null,
    receipt_id uuid references workflow_receipts(id) on delete cascade not null,
    receipt_hash text not null,
    merkle_proof text[] not null default '{}',
    position integer not null,
    created_at timestamptz not null default now(),
    constraint clearing_block_items_position_check check (position >= 0)
);

create unique index if not exists idx_clearing_block_items_receipt_id on clearing_block_items(receipt_id);
create index if not exists idx_clearing_block_items_block_id on clearing_block_items(block_id, position);

create table if not exists credit_ledger (
    id uuid primary key default gen_random_uuid(),
    run_id uuid references workflow_runs(id) on delete set null,
    user_id text references profiles(id) on delete cascade not null,
    attempt_no integer not null default 1,
    decision_id uuid references user_decisions(id) on delete set null,
    settlement_key text not null,
    delta numeric(12, 4) not null,
    reason text not null,
    settlement text not null default 'pending',
    created_at timestamptz not null default now(),
    constraint credit_ledger_settlement_check check (settlement in ('pending', 'consumed', 'refunded', 'partial'))
);

create index if not exists idx_credit_ledger_user_id on credit_ledger(user_id, created_at desc);
create index if not exists idx_credit_ledger_run_id on credit_ledger(run_id);
alter table credit_ledger alter column delta type numeric(12, 4) using delta::numeric;
alter table credit_ledger add column if not exists attempt_no integer not null default 1;
alter table credit_ledger add column if not exists decision_id uuid references user_decisions(id) on delete set null;
alter table credit_ledger add column if not exists settlement_key text;
update credit_ledger set settlement_key = 'legacy:' || id::text where settlement_key is null;
alter table credit_ledger alter column settlement_key set not null;
create unique index if not exists idx_credit_ledger_settlement_key on credit_ledger(run_id, settlement_key)
where run_id is not null;

insert into credit_ledger (
    run_id, user_id, attempt_no, settlement_key, delta, reason, settlement
)
select
    r.id,
    r.user_id,
    r.current_attempt_no,
    'legacy_technical_failure:' || r.current_attempt_no::text,
    r.credit_reserved,
    'legacy_technical_failure',
    'refunded'
from workflow_runs r
join workflow_receipts wr on wr.run_id = r.id
where r.result_type = 'technical_failure'
  and r.credit_settlement = 'pending'
  and wr.receipt_type = 'analysis'
  and wr.is_current = true
  and wr.idempotency_key like 'legacy:%'
  and wr.verdict in ('fail', 'refund')
on conflict (run_id, settlement_key) where run_id is not null do nothing;

with refunded_runs as (
    update workflow_runs r
    set status = 'failed',
        credit_settlement = 'refunded',
        completed_at = coalesce(r.completed_at, now())
    where r.result_type = 'technical_failure'
      and r.credit_settlement = 'pending'
      and exists (
          select 1
          from workflow_receipts wr
          where wr.run_id = r.id
            and wr.receipt_type = 'analysis'
            and wr.is_current = true
            and wr.idempotency_key like 'legacy:%'
            and wr.verdict in ('fail', 'refund')
      )
    returning r.work_order_id, r.user_id
)
update work_orders wo
set status = 'failed'
from refunded_runs
where wo.id = refunded_runs.work_order_id and wo.user_id = refunded_runs.user_id;

create table if not exists workflow_reputation_snapshots (
    id uuid primary key default gen_random_uuid(),
    requester_id text references profiles(id) on delete cascade,
    listing_id text not null,
    workflow_id text not null,
    workflow_version text not null default 'v0',
    source_type text not null default 'unknown',
    operator_id text not null default 'unknown',
    model_provenance_bucket text not null default 'unknown',
    policy_version text not null default 'v0',
    is_current boolean not null default true,
    run_count integer not null default 0,
    operational_success_count integer not null default 0,
    technical_failure_count integer not null default 0,
    confirmed_count integer not null default 0,
    edited_count integer not null default 0,
    rejected_count integer not null default 0,
    source_only_count integer not null default 0,
    median_latency_ms double precision,
    user_decision_coverage double precision not null default 0,
    operational_success_rate double precision not null default 0,
    confirmation_rate double precision not null default 0,
    edit_rate double precision not null default 0,
    rejection_rate double precision not null default 0,
    technical_failure_rate double precision not null default 0,
    pass_count integer not null default 0,
    partial_count integer not null default 0,
    fail_count integer not null default 0,
    refund_count integer not null default 0,
    confirmed_save_count integer not null default 0,
    user_rejection_count integer not null default 0,
    hallucination_report_count integer not null default 0,
    created_at timestamptz not null default now()
);

create index if not exists idx_workflow_reputation_listing on workflow_reputation_snapshots(listing_id, created_at desc);
alter table workflow_reputation_snapshots add column if not exists requester_id text references profiles(id) on delete cascade;
alter table workflow_reputation_snapshots add column if not exists workflow_version text not null default 'v0';
alter table workflow_reputation_snapshots add column if not exists source_type text not null default 'unknown';
alter table workflow_reputation_snapshots add column if not exists operator_id text not null default 'unknown';
alter table workflow_reputation_snapshots add column if not exists model_provenance_bucket text not null default 'unknown';
alter table workflow_reputation_snapshots add column if not exists policy_version text not null default 'v0';
alter table workflow_reputation_snapshots add column if not exists is_current boolean not null default true;
alter table workflow_reputation_snapshots add column if not exists operational_success_count integer not null default 0;
alter table workflow_reputation_snapshots add column if not exists technical_failure_count integer not null default 0;
alter table workflow_reputation_snapshots add column if not exists confirmed_count integer not null default 0;
alter table workflow_reputation_snapshots add column if not exists edited_count integer not null default 0;
alter table workflow_reputation_snapshots add column if not exists rejected_count integer not null default 0;
alter table workflow_reputation_snapshots add column if not exists source_only_count integer not null default 0;
alter table workflow_reputation_snapshots add column if not exists median_latency_ms double precision;
alter table workflow_reputation_snapshots add column if not exists user_decision_coverage double precision not null default 0;
alter table workflow_reputation_snapshots add column if not exists operational_success_rate double precision not null default 0;
alter table workflow_reputation_snapshots add column if not exists confirmation_rate double precision not null default 0;
alter table workflow_reputation_snapshots add column if not exists edit_rate double precision not null default 0;
alter table workflow_reputation_snapshots add column if not exists rejection_rate double precision not null default 0;
alter table workflow_reputation_snapshots add column if not exists technical_failure_rate double precision not null default 0;
create unique index if not exists idx_workflow_reputation_current_subject
on workflow_reputation_snapshots (
    requester_id, workflow_id, workflow_version, source_type,
    operator_id, model_provenance_bucket, policy_version
)
where is_current and requester_id is not null;

insert into agent_capabilities (id, agent_family, vertical, action, description, risk_level, input_schema, output_schema)
values
    (
        'R8.rank_places',
        'R8',
        'places',
        'rank_places',
        'Rank candidate places against user taste, trip context, and constraints.',
        'read',
        '{"type":"object","required":["candidates"],"properties":{"candidates":{"type":"array"},"context":{"type":"object"}}}'::jsonb,
        '{"type":"object","required":["ranked_items"],"properties":{"ranked_items":{"type":"array"}}}'::jsonb
    ),
    (
        'R8.explain_match',
        'R8',
        'places',
        'explain_match',
        'Explain why a candidate matches or does not match the user taste profile.',
        'read',
        '{"type":"object","required":["candidate"],"properties":{"candidate":{"type":"object"},"user_memory":{"type":"object"}}}'::jsonb,
        '{"type":"object","required":["reasons"],"properties":{"reasons":{"type":"array"},"warnings":{"type":"array"}}}'::jsonb
    ),
    (
        'SLR.restaurants.search_availability',
        'SLR',
        'restaurants',
        'search_availability',
        'Check restaurant availability or handoff links without confirming a reservation.',
        'quote',
        '{"type":"object","required":["party_size","date"],"properties":{"party_size":{"type":"number"},"date":{"type":"string"},"place":{"type":"object"}}}'::jsonb,
        '{"type":"object","required":["options"],"properties":{"options":{"type":"array"},"handoff_url":{"type":"string"}}}'::jsonb
    ),
    (
        'SLR.flights.search_itineraries',
        'SLR',
        'flights',
        'search_itineraries',
        'Search flight itinerary options without booking or payment.',
        'quote',
        '{"type":"object","required":["origin","destination","departure_date"],"properties":{"origin":{"type":"string"},"destination":{"type":"string"},"departure_date":{"type":"string"},"return_date":{"type":"string"}}}'::jsonb,
        '{"type":"object","required":["itineraries"],"properties":{"itineraries":{"type":"array"},"handoff_url":{"type":"string"}}}'::jsonb
    ),
    (
        'SLR.cafe.place_order',
        'SLR',
        'cafe',
        'place_order',
        'Place a cafe/food order via SLL-R from buyer intent + location, charge (card-on-file or pay link), and return a receipt.',
        'purchase',
        '{"type":"object","required":["query"],"properties":{"query":{"type":"string"},"location":{"type":"object","properties":{"lat":{"type":"number"},"lng":{"type":"number"}}}}}'::jsonb,
        '{"type":"object","required":["order_id","status"],"properties":{"order_id":{"type":"string"},"status":{"type":"string"},"receipt_url":{"type":"string"}}}'::jsonb
    )
on conflict (id) do update
set agent_family = excluded.agent_family,
    vertical = excluded.vertical,
    action = excluded.action,
    description = excluded.description,
    risk_level = excluded.risk_level,
    input_schema = excluded.input_schema,
    output_schema = excluded.output_schema,
    enabled = true,
    updated_at = now();

create table if not exists collections (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    name text not null,
    emoji text not null default '📍',
    created_at timestamptz not null default now()
);

create table if not exists collection_places (
    collection_id uuid references collections(id) on delete cascade,
    place_id uuid references places(id) on delete cascade,
    primary key (collection_id, place_id)
);

create table if not exists ig_bot_links (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    ig_user_id text not null unique,
    ig_username text,
    verified boolean not null default false,
    verification_code text,
    created_at timestamptz not null default now(),
    verified_at timestamptz
);

create index if not exists idx_ig_bot_links_ig_user_id on ig_bot_links(ig_user_id);
create index if not exists idx_ig_bot_links_user_id on ig_bot_links(user_id);

create or replace function update_updated_at()
returns trigger as $$
begin
    new.updated_at = now();
    return new;
end;
$$ language plpgsql;

drop trigger if exists update_profiles_updated_at on profiles;
create trigger update_profiles_updated_at before update on profiles
    for each row execute procedure update_updated_at();

drop trigger if exists update_places_updated_at on places;
create trigger update_places_updated_at before update on places
    for each row execute procedure update_updated_at();

drop trigger if exists update_place_visibility_updated_at on place_visibility;
create trigger update_place_visibility_updated_at before update on place_visibility
    for each row execute procedure update_updated_at();

drop trigger if exists update_place_social_signals_updated_at on place_social_signals;
create trigger update_place_social_signals_updated_at before update on place_social_signals
    for each row execute procedure update_updated_at();

drop trigger if exists update_trips_updated_at on trips;
create trigger update_trips_updated_at before update on trips
    for each row execute procedure update_updated_at();

drop trigger if exists update_captures_updated_at on captures;
create trigger update_captures_updated_at before update on captures
    for each row execute procedure update_updated_at();

drop trigger if exists update_place_candidates_updated_at on place_candidates;
create trigger update_place_candidates_updated_at before update on place_candidates
    for each row execute procedure update_updated_at();

drop trigger if exists update_place_claims_updated_at on place_claims;
create trigger update_place_claims_updated_at before update on place_claims
    for each row execute procedure update_updated_at();

drop trigger if exists update_agent_capabilities_updated_at on agent_capabilities;
create trigger update_agent_capabilities_updated_at before update on agent_capabilities
    for each row execute procedure update_updated_at();

drop trigger if exists update_recommendation_sets_updated_at on recommendation_sets;
create trigger update_recommendation_sets_updated_at before update on recommendation_sets
    for each row execute procedure update_updated_at();

drop trigger if exists update_agent_tool_calls_updated_at on agent_tool_calls;
create trigger update_agent_tool_calls_updated_at before update on agent_tool_calls
    for each row execute procedure update_updated_at();

drop trigger if exists update_work_orders_updated_at on work_orders;
create trigger update_work_orders_updated_at before update on work_orders
    for each row execute procedure update_updated_at();

drop trigger if exists update_workflow_runs_updated_at on workflow_runs;
create trigger update_workflow_runs_updated_at before update on workflow_runs
    for each row execute procedure update_updated_at();

-- Collaborative lists v2: server-backed lists + membership ACL + short share codes
-- (specs/2026-08-12-collaborative-lists-v2-server.md)

create table if not exists lists (
    id uuid primary key default gen_random_uuid(),
    owner_id text references profiles(id) on delete cascade not null,
    title text not null,
    note text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_lists_owner on lists(owner_id);

create table if not exists list_items (
    id uuid primary key default gen_random_uuid(),
    list_id uuid references lists(id) on delete cascade not null,
    added_by text references profiles(id) on delete set null,
    payload jsonb not null,
    normalized_place_key text,
    created_at timestamptz not null default now()
);

alter table list_items add column if not exists normalized_place_key text;

create index if not exists idx_list_items_list on list_items(list_id);
create index if not exists idx_list_items_list_normalized_place_key
    on list_items(list_id, normalized_place_key) where normalized_place_key is not null;

create table if not exists list_item_votes (
    list_id uuid references lists(id) on delete cascade not null,
    list_item_id uuid references list_items(id) on delete cascade not null,
    user_id text references profiles(id) on delete cascade not null,
    created_at timestamptz not null default now(),
    primary key (list_item_id, user_id)
);

create index if not exists idx_list_item_votes_list_item on list_item_votes(list_id, list_item_id);
create index if not exists idx_list_item_votes_list_user on list_item_votes(list_id, user_id);

create table if not exists list_members (
    id uuid primary key default gen_random_uuid(),
    list_id uuid references lists(id) on delete cascade not null,
    user_id text references profiles(id) on delete cascade not null,
    role text not null,
    created_at timestamptz not null default now(),
    constraint list_members_role_check check (role in ('owner', 'editor', 'viewer')),
    constraint list_members_unique_member unique (list_id, user_id)
);

create index if not exists idx_list_members_user on list_members(user_id);

create table if not exists list_share_codes (
    id uuid primary key default gen_random_uuid(),
    list_id uuid references lists(id) on delete cascade not null,
    code text not null unique,
    role text not null,
    created_by text references profiles(id) on delete cascade not null,
    expires_at timestamptz default (now() + interval '90 days'),
    created_at timestamptz not null default now(),
    constraint list_share_codes_code_check check (code ~ '^[A-Za-z0-9_-]{6,32}$'),
    constraint list_share_codes_role_check check (role in ('editor', 'viewer'))
);

create index if not exists idx_list_share_codes_list on list_share_codes(list_id);

drop trigger if exists update_lists_updated_at on lists;
create trigger update_lists_updated_at before update on lists
    for each row execute procedure update_updated_at();

-- Verified Apple subscription entitlements.
--
-- Written only from a signature-verified StoreKit transaction or an App Store
-- Server Notification; never from a client claim. `original_transaction_id` is
-- the stable subscription identity across renewals, so it is the natural key.
--
-- Stores no payment instrument, price, receipt blob, or Apple account
-- identifier -- only what is needed to answer "is this user Pro right now".
create table if not exists subscription_entitlements (
    id uuid primary key default gen_random_uuid(),
    user_id text references profiles(id) on delete cascade not null,
    original_transaction_id text not null unique,
    transaction_id text,
    purchase_date_ms bigint,
    signed_date_ms bigint,
    product_id text not null,
    status text not null,
    environment text not null default 'Production',
    expires_at timestamptz,
    last_verified_at timestamptz not null default now(),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint subscription_entitlements_status_check check (
        status in ('active', 'expired', 'revoked', 'none')
    ),
    constraint subscription_entitlements_environment_check check (
        environment in ('Production', 'Sandbox', 'Xcode')
    )
);

-- Existing rows retain their owner and status until ordered signed evidence
-- can safely seed these fields. Do not invent a version from arrival time.
alter table subscription_entitlements add column if not exists transaction_id text;
alter table subscription_entitlements add column if not exists purchase_date_ms bigint;
alter table subscription_entitlements add column if not exists signed_date_ms bigint;

-- One verified event state per unregistered subscription. No account owner is
-- assigned until authenticated registration supplies its signed account token.
-- Retain refund state until that registration atomically consumes it; no TTL may
-- remove denial evidence and make an old receipt eligible again.
create table if not exists pending_subscription_notifications (
    original_transaction_id text primary key,
    transaction_id text not null,
    app_account_token uuid,
    product_id text not null,
    status text not null check (status in ('active', 'expired', 'revoked', 'none')),
    environment text not null check (environment in ('Production', 'Sandbox', 'Xcode')),
    expires_at timestamptz not null,
    purchase_date_ms bigint not null,
    signed_date_ms bigint not null,
    revocation_reversed boolean not null default false
);

-- Entitlement state is backend-only, including on Supabase public schemas.
-- Optional analytics only. No inferred backfill from access status or arrival time.
alter table subscription_entitlements add column if not exists trial_started_ms bigint;
alter table subscription_entitlements add column if not exists trial_ends_ms bigint;
alter table subscription_entitlements add column if not exists first_paid_renewal_ms bigint;
alter table pending_subscription_notifications add column if not exists trial_started_ms bigint;
alter table pending_subscription_notifications add column if not exists trial_ends_ms bigint;
alter table pending_subscription_notifications add column if not exists first_paid_renewal_ms bigint;

-- RLS is default-deny for non-owners; table revokes also block TRUNCATE, which
-- RLS does not cover. Remove copied default grants and any older direct grants.
alter table subscription_entitlements enable row level security;
alter table pending_subscription_notifications enable row level security;
revoke all privileges on table subscription_entitlements, pending_subscription_notifications from public;
do $$
declare browser_role text;
begin
    for browser_role in select rolname from pg_roles where rolname in ('anon', 'authenticated') loop
        execute format('revoke all privileges on table subscription_entitlements, pending_subscription_notifications from %I', browser_role);
    end loop;
end $$;

create index if not exists idx_subscription_entitlements_user
    on subscription_entitlements(user_id, status);

drop trigger if exists update_subscription_entitlements_updated_at on subscription_entitlements;
create trigger update_subscription_entitlements_updated_at before update on subscription_entitlements
    for each row execute procedure update_updated_at();

-- Correlated social-analysis accounting and recovery (also available as standalone migration).
-- Apply after schema.sql. Additive, idempotent; never applied automatically by the app.
-- Internal operational metadata only. No prompts, source URLs, queries or place notes.
create table if not exists analysis_sessions (
 id uuid primary key, user_id text not null references profiles(id) on delete cascade,
 started_at timestamptz not null default now(), finished_at timestamptz,
 events_truncated boolean not null default false,
 client_events_expected boolean not null default true, client_events_received boolean not null default false,
 outcome text check(outcome in ('review_candidate','source_only','failed','cancelled')),
 unique(id,user_id)
);
alter table analysis_sessions add column if not exists client_events_expected boolean not null default true;
alter table analysis_sessions add column if not exists client_events_received boolean not null default false;
create index if not exists analysis_sessions_owner_day on analysis_sessions(user_id,started_at);
create table if not exists analysis_usage_events (
 id uuid primary key, analysis_id uuid not null, user_id text not null,
 operation text not null check(operation in ('google_places','gemini','metadata','public_search','media_download','rubric','local_ocr','local_asr','apple_maps','china_places','monid_social')),
 model text, origin text not null check(origin in ('server','client')),
 outcome text not null check(outcome in ('pending','success','failure','cancelled')),
 reserved_micros bigint check(reserved_micros>=0), estimated_micros bigint check(estimated_micros>=0),
 duration_ms integer check(duration_ms>=0), input_tokens bigint check(input_tokens>=0),output_tokens bigint check(output_tokens>=0),
 thinking_tokens bigint check(thinking_tokens>=0),cached_tokens bigint check(cached_tokens>=0),total_tokens bigint check(total_tokens>=0),
 price_version text, created_at timestamptz not null default now(),
 foreign key(analysis_id,user_id) references analysis_sessions(id,user_id) on delete cascade
);
do $$
declare
 existing_constraint text;
begin
 for existing_constraint in
  select conname from pg_constraint
  where conrelid = 'analysis_usage_events'::regclass
    and contype = 'c'
    and pg_get_constraintdef(oid) like '%operation%'
    and pg_get_constraintdef(oid) not like '%monid_social%'
 loop
  execute format('alter table analysis_usage_events drop constraint %I', existing_constraint);
 end loop;
 if not exists (
  select 1 from pg_constraint
  where conrelid = 'analysis_usage_events'::regclass
    and contype = 'c'
    and pg_get_constraintdef(oid) like '%operation%'
    and pg_get_constraintdef(oid) like '%monid_social%'
 ) then
  alter table analysis_usage_events
   add constraint analysis_usage_events_operation_check
   check (operation in ('google_places','gemini','metadata','public_search','media_download','rubric','local_ocr','local_asr','apple_maps','china_places','monid_social'));
 end if;
end $$;
create index if not exists analysis_events_day on analysis_usage_events(created_at) where origin='server';
create index if not exists analysis_events_owner on analysis_usage_events(user_id,analysis_id);
create table if not exists analysis_captures (
 analysis_id uuid not null, capture_id uuid not null references captures(id) on delete cascade,
 user_id text not null, primary key(analysis_id,capture_id),
 foreign key(analysis_id,user_id) references analysis_sessions(id,user_id) on delete cascade
);
-- Cache is private recovery output, separately scoped from operational usage records.
create table if not exists analysis_recovery_runs (
 key text primary key, user_id text not null references profiles(id) on delete cascade,
 capture_id uuid not null references captures(id) on delete cascade,
 state text not null check(state in ('running','completed','failed')),
 lease_token uuid not null,lease_expires_at timestamptz not null,result jsonb,updated_at timestamptz not null
);
create index if not exists analysis_recovery_expiry on analysis_recovery_runs(lease_expires_at);

-- Restricted, revocable Share Extension sessions. Tokens are stored only as
-- SHA-256 hashes; analysis claims prevent billed replay and input substitution.
create table if not exists share_extension_sessions (
    id uuid primary key default gen_random_uuid(),
    owner_id text not null references profiles(id) on delete cascade,
    owner_subject text not null,
    installation_id uuid not null,
    token_hash text not null unique,
    expires_at timestamptz not null,
    revoked_at timestamptz,
    created_at timestamptz not null default now(),
    constraint share_extension_sessions_token_hash_check check (token_hash ~ '^[0-9a-f]{64}$')
);
create unique index if not exists share_extension_sessions_active_install
    on share_extension_sessions(owner_id, installation_id) where revoked_at is null;
create index if not exists share_extension_sessions_expiry
    on share_extension_sessions(expires_at) where revoked_at is null;

create table if not exists share_extension_analyses (
    analysis_id uuid primary key,
    session_id uuid not null references share_extension_sessions(id) on delete cascade,
    request_hash text not null,
    status text not null,
    response jsonb,
    created_at timestamptz not null default now(),
    finished_at timestamptz,
    constraint share_extension_analyses_request_hash_check check (request_hash ~ '^[0-9a-f]{64}$'),
    constraint share_extension_analyses_status_check check (status in ('pending', 'completed', 'failed')),
    constraint share_extension_analyses_response_check check (
        (status = 'completed' and response is not null and jsonb_typeof(response) = 'object')
        or (status <> 'completed' and response is null)
    )
);
create index if not exists share_extension_analyses_session_created
    on share_extension_analyses(session_id, created_at desc);

-- Multi-provider editorial venues for curated Explore & cross-platform attribution.
-- Distinct from canonical-social-places.sql (`canonical_places` / `place_social_links`,
-- keyed by `savvy_place_id`), which serves the production canonical social-places API.
-- Supports both global Google/Apple WGS84 venues and Mainland China AMap GCJ02 venues.
-- Coordinates may remain NULL until verified by an authoritative provider; never store (0, 0).
create table if not exists editorial_canonical_places (
    id uuid primary key default gen_random_uuid(),
    provider text not null,
    provider_place_id text not null,
    google_place_id text,
    amap_id text,
    name text not null,
    name_en text,
    local_name text,
    address text not null default '',
    local_address text,
    city text not null default '',
    category text not null default 'food',
    latitude double precision,
    longitude double precision,
    coordinate_system text not null default 'WGS84',
    map_href text,
    curation text,
    curation_en text,
    metro text,
    metro_en text,
    verified_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint editorial_canonical_places_provider_check check (
        provider in ('google_places', 'amap', 'apple_maps', 'taipei_catalog')
    ),
    constraint editorial_canonical_places_provider_place_id_check check (
        length(btrim(provider_place_id)) between 1 and 200
    ),
    constraint editorial_canonical_places_coordinate_system_check check (
        (provider = 'amap' and coordinate_system in ('GCJ02', 'WGS84'))
        or (provider <> 'amap' and coordinate_system = 'WGS84')
    ),
    constraint editorial_canonical_places_coordinates_check check (
        (latitude is null and longitude is null)
        or (
            latitude is not null
            and longitude is not null
            and latitude between -90 and 90
            and longitude between -180 and 180
            and not (latitude = 0 and longitude = 0)
        )
    )
);

create unique index if not exists idx_editorial_canonical_places_provider_identity
    on editorial_canonical_places(provider, provider_place_id);
create unique index if not exists idx_editorial_canonical_places_google_place_id
    on editorial_canonical_places(google_place_id) where google_place_id is not null;
create unique index if not exists idx_editorial_canonical_places_amap_id
    on editorial_canonical_places(amap_id) where amap_id is not null;
create index if not exists idx_editorial_canonical_places_city_provider
    on editorial_canonical_places(city, provider);
create index if not exists idx_editorial_canonical_places_lat_lng
    on editorial_canonical_places(latitude, longitude) where latitude is not null and longitude is not null;

drop trigger if exists update_editorial_canonical_places_updated_at on editorial_canonical_places;
create trigger update_editorial_canonical_places_updated_at before update on editorial_canonical_places
    for each row execute procedure update_updated_at();

-- Many-to-many links between editorial venues and public multi-platform social posts.
-- One post may reference multiple venues, and one venue may be covered across all 7 platforms.
create table if not exists editorial_place_social_links (
    id uuid primary key default gen_random_uuid(),
    canonical_place_id uuid not null references editorial_canonical_places(id) on delete cascade,
    platform text not null,
    external_post_id text not null,
    source_url text not null,
    author_name text,
    author_handle text,
    title text not null default '',
    published_at timestamptz,
    published_on date,
    verified_at timestamptz,
    location_evidence text not null default 'reviewed_match',
    visibility text not null default 'public',
    highlight_rank smallint,
    source_slug text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint editorial_place_social_links_platform_check check (
        platform in ('threads', 'instagram', 'xiaohongshu', 'youtube', 'tiktok', 'douyin', 'x')
    ),
    constraint editorial_place_social_links_external_post_id_check check (
        length(btrim(external_post_id)) between 1 and 120
    ),
    constraint editorial_place_social_links_source_url_check check (
        source_url ~ '^https://'
    ),
    constraint editorial_place_social_links_evidence_check check (
        location_evidence in ('explicit_geotag', 'reviewed_match')
    ),
    constraint editorial_place_social_links_visibility_check check (
        visibility in ('public', 'hidden')
    ),
    constraint editorial_place_social_links_highlight_rank_check check (
        highlight_rank is null or highlight_rank between 1 and 3
    )
);

create unique index if not exists idx_editorial_place_social_links_dedup
    on editorial_place_social_links(canonical_place_id, platform, external_post_id);
create index if not exists idx_editorial_place_social_links_platform_verified
    on editorial_place_social_links(platform, verified_at desc) where visibility = 'public';
create index if not exists idx_editorial_place_social_links_place
    on editorial_place_social_links(canonical_place_id, verified_at desc);

drop trigger if exists update_editorial_place_social_links_updated_at on editorial_place_social_links;
create trigger update_editorial_place_social_links_updated_at before update on editorial_place_social_links
    for each row execute procedure update_updated_at();

create table if not exists public_url_extraction_cache (
    source_key text not null check (source_key ~ '^[a-f0-9]{64}$'),
    input_key text not null check (input_key ~ '^[a-f0-9]{64}$'),
    extracted jsonb not null check (octet_length(extracted::text) <= 65536),
    expires_at timestamptz not null,
    created_at timestamptz not null default clock_timestamp(),
    primary key (source_key, input_key)
);

create index if not exists idx_public_url_extraction_cache_expires
    on public_url_extraction_cache (expires_at);

-- Async Share Extension background parse queue + APNs device push tokens
create table if not exists share_extension_async_jobs (
    id uuid primary key default gen_random_uuid(),
    user_id text not null references profiles(id) on delete cascade,
    owner_subject text,
    source_url text not null,
    caption text,
    ocr_text text,
    idempotency_key text,
    request_hash text not null,
    status text not null default 'queued',
    result_payload jsonb,
    place_count int not null default 0,
    error_code text,
    lease_expires_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint share_extension_async_jobs_status_check check (
        status in ('queued', 'processing', 'ready_for_review', 'failed')
    ),
    constraint share_extension_async_jobs_place_count_check check (place_count >= 0),
    constraint share_extension_async_jobs_request_hash_check check (request_hash ~ '^[0-9a-f]{64}$')
);

alter table share_extension_async_jobs
    add column if not exists owner_subject text;
alter table share_extension_async_jobs
    add column if not exists ocr_text text;
alter table share_extension_async_jobs
    add column if not exists lease_expires_at timestamptz;

create index if not exists idx_share_extension_async_jobs_user_created
    on share_extension_async_jobs(user_id, created_at desc);
create unique index if not exists idx_share_extension_async_jobs_user_idempotency
    on share_extension_async_jobs(user_id, idempotency_key)
    where idempotency_key is not null;
create index if not exists idx_share_extension_async_jobs_user_request_hash
    on share_extension_async_jobs(user_id, request_hash, created_at desc);
create index if not exists idx_share_extension_async_jobs_recoverable
    on share_extension_async_jobs(status, lease_expires_at, updated_at)
    where status in ('queued', 'processing');

create table if not exists device_push_tokens (
    user_id text not null references profiles(id) on delete cascade,
    device_token text not null,
    platform text not null default 'ios',
    environment text not null default 'production',
    updated_at timestamptz not null default now(),
    constraint device_push_tokens_user_token_unique unique (user_id, device_token),
    constraint device_push_tokens_platform_check check (platform in ('ios')),
    constraint device_push_tokens_environment_check check (environment in ('production', 'sandbox')),
    constraint device_push_tokens_token_format_check check (device_token ~ '^[0-9a-f]{32,256}$')
);

create index if not exists idx_device_push_tokens_user
    on device_push_tokens(user_id);

-- Backend-owned table privacy boundary
-- Explicit source-owned allowlist: never blanket-revoke existing public tables.
-- Apply in the intended schema as its backend table creator/owner. Browser
-- table grants inherited from a global default ACL or through role membership
-- (including SET-able NOINHERIT memberships) need separate authorization.
-- Implicit predefined privileges (pg_read_all_data, pg_write_all_data,
-- pg_maintain) and SUPERUSER/BYPASSRLS memberships also need separate
-- authorization; they do not appear in table ACLs.
-- Table REVOKE does not remove sequence privileges. Current-creator default
-- sequence grants to PUBLIC/anon/authenticated are revoked globally and in
-- this schema; owned serial/identity sequences of managed tables are revoked
-- the same way. Inherited sequence grants need separate authorization.
-- Direct PUBLIC/anon/authenticated revokes do not remove privileges granted
-- to a parent role that those browser roles can inherit or SET ROLE to.
-- Schema CREATE granted to PUBLIC/anon/authenticated is revoked so a browser
-- role cannot pre-create an absent runtime table. Inherited or foreign-grantor
-- schema CREATE needs separate authorization.
-- Database CREATE is revoked the same way so a browser role cannot create a
-- schema named after the backend login and shadow unqualified names via the
-- default "$user", public search path. Inherited or foreign-grantor database
-- CREATE needs separate authorization.
-- Target public unless save.privacy_schema is set. current_schema() follows
-- "$user" or DATABASE_URL and can miss the runtime schema.
do $backend_data_privacy$
declare
    target_schema text := coalesce(nullif(current_setting('save.privacy_schema', true), ''), 'public');
    managed_table text;
    browser_role text;
    seq_name text;
    managed_tables text[] := array[
        'agent_capabilities',
        'agent_decisions',
        'agent_tool_calls',
        'ai_usage_events',
        'analysis_captures',
        'analysis_recovery_runs',
        'analysis_sessions',
        'analysis_usage_events',
        'candidate_extraction_inputs',
        'canonical_place_aliases',
        'canonical_places',
        'captures',
        'claim_usage_receipts',
        'clearing_block_items',
        'clearing_blocks',
        'collection_places',
        'collections',
        'credit_ledger',
        'daily_ai_quota_usage',
        'device_push_tokens',
        'editorial_canonical_places',
        'editorial_place_social_links',
        'evidence_items',
        'extraction_cache_epochs',
        'follows',
        'friend_rating_saves',
        'friend_restaurant_ratings',
        'friend_share_events',
        'ig_bot_links',
        'list_item_votes',
        'list_items',
        'list_members',
        'list_share_codes',
        'lists',
        'memory_preferences',
        'pending_subscription_notifications',
        'place_candidates',
        'place_claims',
        'place_identity_feedback',
        'place_organic_trending',
        'place_signal_state',
        'place_social_links',
        'place_social_signals',
        'place_visibility',
        'places',
        'profiles',
        'public_url_extraction_cache',
        'recommendation_analysis_receipts',
        'recommendation_items',
        'recommendation_outcomes',
        'recommendation_sets',
        'related_place_source_packs',
        'semantic_extraction_cache',
        'sendblue_conversation_state',
        'sendblue_reviews',
        'sendblue_saved_places',
        'sendblue_sllr_buyers',
        'sendblue_sllr_notified_runs',
        'sendblue_user_locations',
        'sendblue_verified_visits',
        'share_extension_analyses',
        'share_extension_async_jobs',
        'share_extension_sessions',
        'shared_place_links',
        'source_artifacts',
        'subscription_entitlements',
        'trending_city_demand',
        'trending_refresh_runs',
        'trip_stops',
        'trips',
        'user_channels',
        'user_decisions',
        'work_orders',
        'workflow_receipts',
        'workflow_reputation_snapshots',
        'workflow_runs',
        'workflow_steps'
    ];
begin
    -- MEMBER covers INHERIT (USAGE) and SET-able NOINHERIT memberships.
    -- SET ROLE parent can then use parent grants, including TRUNCATE, which
    -- RLS does not govern. Implicit predefined data/maintenance roles and
    -- SUPERUSER/BYPASSRLS also survive REVOKE and ordinary RLS; name lookup
    -- is a no-op on servers where pg_maintain does not exist.
    if exists (
        select 1 from pg_roles browser
        where browser.rolname in ('anon', 'authenticated')
          and (
              pg_has_role(browser.oid, current_user::regrole, 'MEMBER')
              or exists (
                  select 1 from pg_roles privileged
                  where (
                      privileged.rolsuper
                      or privileged.rolbypassrls
                      or privileged.rolname in ('pg_read_all_data', 'pg_write_all_data', 'pg_maintain')
                  )
                    and pg_has_role(browser.oid, privileged.oid, 'MEMBER')
              )
          )
    ) then
        raise exception 'Browser role membership reaches a backend owner or privileged role; separate authorized remediation required';
    end if;

    if exists (
        select 1 from pg_default_acl d
        cross join lateral aclexplode(d.defaclacl) a
        where d.defaclrole = current_user::regrole
          and d.defaclnamespace = 0 and d.defaclobjtype = 'r'
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  join pg_roles granted on granted.oid = a.grantee
                  where browser.rolname in ('anon', 'authenticated')
                    and pg_has_role(browser.oid, granted.oid, 'MEMBER')
              )
          )
    ) then
        raise exception 'Global default table grants to browser roles require separate authorized remediation';
    end if;

    -- Parent-role schema defaults and existing table/owner grants are not
    -- removed by the PUBLIC/anon/authenticated revokes below. Refuse before
    -- changing any ACL so a membership hole cannot remain after a "successful"
    -- apply, and so refusal stays atomic.
    if exists (
        select 1 from pg_default_acl d
        cross join lateral aclexplode(d.defaclacl) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where d.defaclrole = current_user::regrole
          and d.defaclnamespace = target_schema::regnamespace
          and d.defaclobjtype = 'r'
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) or exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) or exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_roles owner on owner.oid = c.relowner
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where browser.oid <> owner.oid
          and pg_has_role(browser.oid, owner.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role table grants inherited through role membership require separate authorized remediation';
    end if;

    -- Table owners keep implicit privileges that REVOKE cannot remove, and
    -- RLS without FORCE does not apply to the owner. Direct browser-role
    -- ownership is therefore an incompatible state.
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_roles owner on owner.oid = c.relowner
        where owner.rolname in ('anon', 'authenticated')
    ) then
        raise exception 'Managed table ownership by a browser role requires separate authorized remediation';
    end if;

    -- Table-level REVOKE leaves pg_attribute.attacl intact. Column SELECT/
    -- UPDATE/REFERENCES grants can still expose or mutate data under an
    -- existing policy or through foreign-key checks.
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_attribute col on col.attrelid = c.oid
        cross join lateral aclexplode(col.attacl) a
        where col.attnum > 0 and not col.attisdropped
          and col.attacl is not null
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  join pg_roles granted on granted.oid = a.grantee
                  where browser.rolname in ('anon', 'authenticated')
                    and pg_has_role(browser.oid, granted.oid, 'MEMBER')
              )
          )
    ) then
        raise exception 'Browser-role column grants require separate authorized remediation';
    end if;

    -- Owner REVOKE cannot remove privileges granted by another role. A
    -- delegated GRANT OPTION holder can grant TRUNCATE to PUBLIC/anon/
    -- authenticated; those entries survive and bypass RLS.
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
        where a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role table grants issued by another grantor require separate authorized remediation';
    end if;

    -- Sequence defaults and owned serial/identity sequences are not covered by
    -- table REVOKE. Direct PUBLIC/anon/authenticated grants are revoked below.
    -- MEMBER-reachable parent grants are not removed and must be refused.
    if exists (
        select 1 from pg_default_acl d
        cross join lateral aclexplode(d.defaclacl) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where d.defaclrole = current_user::regrole
          and d.defaclobjtype = 'S'
          and (d.defaclnamespace = 0 or d.defaclnamespace = target_schema::regnamespace)
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) or exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_depend dep on dep.refobjid = c.oid
          and dep.classid = 'pg_class'::regclass
          and dep.refclassid = 'pg_class'::regclass
          and dep.deptype in ('a', 'i')
        join pg_class s on s.oid = dep.objid and s.relkind = 'S'
        cross join lateral aclexplode(s.relacl) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where s.relacl is not null
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role sequence grants inherited through role membership require separate authorized remediation';
    end if;

    -- Owner REVOKE cannot remove sequence privileges granted by another role.
    -- A delegated GRANT OPTION holder can grant UPDATE/SELECT/USAGE to
    -- PUBLIC/anon/authenticated; those entries survive and allow setval.
    if exists (
        select 1
        from unnest(managed_tables) as t(name)
        join pg_class c on c.oid = to_regclass(format('%I.%I', target_schema, t.name))
        join pg_depend dep on dep.refobjid = c.oid
          and dep.classid = 'pg_class'::regclass
          and dep.refclassid = 'pg_class'::regclass
          and dep.deptype in ('a', 'i')
        join pg_class s on s.oid = dep.objid and s.relkind = 'S'
        cross join lateral aclexplode(coalesce(s.relacl, acldefault('S', s.relowner))) a
        where a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role sequence grants issued by another grantor require separate authorized remediation';
    end if;

    -- Schema CREATE is not covered by default table ACLs. PUBLIC still has
    -- CREATE on `public` in PostgreSQL 14 and upgraded databases. A browser
    -- role can pre-create an absent allowlisted runtime table; the startup
    -- create-if-not-exists path then accepts that owner, who bypasses RLS. Direct
    -- PUBLIC/anon/authenticated CREATE is revoked below. MEMBER-reachable
    -- parent CREATE and foreign-grantor CREATE need separate authorization.
    if exists (
        select 1
        from pg_namespace n
        cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where n.oid = target_schema::regnamespace
          and a.privilege_type = 'CREATE'
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role schema CREATE grants inherited through role membership require separate authorized remediation';
    end if;

    if exists (
        select 1
        from pg_namespace n
        cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
        where n.oid = target_schema::regnamespace
          and a.privilege_type = 'CREATE'
          and a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role schema CREATE grants issued by another grantor require separate authorized remediation';
    end if;

    -- Database CREATE is not covered by schema CREATE revokes. A browser
    -- role can create a schema named after the backend login; the default
    -- "$user", public search path then resolves a planted runtime table
    -- before the protected schema. Direct PUBLIC/anon/authenticated
    -- database CREATE is revoked below. MEMBER-reachable parent CREATE and
    -- foreign-grantor CREATE need separate authorization.
    if exists (
        select 1
        from pg_database d
        cross join lateral aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) a
        join pg_roles granted on granted.oid = a.grantee
        join pg_roles browser on browser.rolname in ('anon', 'authenticated')
        where d.datname = current_database()
          and a.privilege_type = 'CREATE'
          and granted.rolname not in ('anon', 'authenticated')
          and pg_has_role(browser.oid, granted.oid, 'MEMBER')
    ) then
        raise exception 'Browser-role database CREATE grants inherited through role membership require separate authorized remediation';
    end if;

    if exists (
        select 1
        from pg_database d
        cross join lateral aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) a
        where d.datname = current_database()
          and a.privilege_type = 'CREATE'
          and a.grantor <> current_user::regrole
          and (
              a.grantee = 0
              or exists (
                  select 1 from pg_roles browser
                  where browser.rolname in ('anon', 'authenticated')
                    and browser.oid = a.grantee
              )
          )
    ) then
        raise exception 'Browser-role database CREATE grants issued by another grantor require separate authorized remediation';
    end if;

    -- Database and schema CREATE are revoked before default table ACLs.
    -- Defaults only protect objects created by current_user; leftover PUBLIC
    -- schema CREATE or database CREATE lets a browser role plant an absent
    -- runtime table and keep ownership through the startup
    -- create-if-not-exists path or a "$user" schema shadow.
    execute format('revoke create on database %I from public', current_database());
    execute format('revoke create on schema %I from public', target_schema);
    for browser_role in select rolname from pg_roles where rolname in ('anon', 'authenticated') loop
        execute format('revoke create on database %I from %I', current_database(), browser_role);
        execute format('revoke create on schema %I from %I', target_schema, browser_role);
    end loop;

    -- Only this creator/schema. Keep service_role grants, all other creators'
    -- defaults, current-creator global TABLE defaults, and every unrelated
    -- existing table unchanged. Later optional/runtime tables start private
    -- even before RLS is enabled. Sequence defaults for this creator are
    -- revoked globally and in this schema so later serial columns start
    -- without browser USAGE/SELECT/UPDATE.
    execute format('alter default privileges for role %I in schema %I revoke all privileges on tables from public', current_user, target_schema);
    execute format('alter default privileges for role %I revoke all privileges on sequences from public', current_user);
    execute format('alter default privileges for role %I in schema %I revoke all privileges on sequences from public', current_user, target_schema);
    for browser_role in select rolname from pg_roles where rolname in ('anon', 'authenticated') loop
        execute format('alter default privileges for role %I in schema %I revoke all privileges on tables from %I', current_user, target_schema, browser_role);
        execute format('alter default privileges for role %I revoke all privileges on sequences from %I', current_user, browser_role);
        execute format('alter default privileges for role %I in schema %I revoke all privileges on sequences from %I', current_user, target_schema, browser_role);
    end loop;

    foreach managed_table in array managed_tables loop
        if to_regclass(format('%I.%I', target_schema, managed_table)) is null then
            continue; -- Optional installations are not created by this migration.
        end if;
        execute format('alter table %I.%I enable row level security', target_schema, managed_table);
        -- TRUNCATE/REFERENCES/TRIGGER (and newer server privileges) also need
        -- revocation: RLS alone does not govern every table operation.
        execute format('revoke all privileges on table %I.%I from public', target_schema, managed_table);
        for browser_role in select rolname from pg_roles where rolname in ('anon', 'authenticated') loop
            execute format('revoke all privileges on table %I.%I from %I', target_schema, managed_table, browser_role);
        end loop;
        -- serial/identity sequences keep a separate ACL. Owner implicit
        -- privileges and existing service_role grants are retained so
        -- backend inserts can still nextval.
        for seq_name in
            select distinct s.relname
            from pg_depend dep
            join pg_class s on s.oid = dep.objid and s.relkind = 'S'
            where dep.refobjid = to_regclass(format('%I.%I', target_schema, managed_table))
              and dep.classid = 'pg_class'::regclass
              and dep.refclassid = 'pg_class'::regclass
              and dep.deptype in ('a', 'i')
        loop
            execute format('revoke all privileges on sequence %I.%I from public', target_schema, seq_name);
            for browser_role in select rolname from pg_roles where rolname in ('anon', 'authenticated') loop
                execute format('revoke all privileges on sequence %I.%I from %I', target_schema, seq_name, browser_role);
            end loop;
        end loop;
    end loop;
end $backend_data_privacy$;
