-- Additive idempotent migration for collaborative list overlap detection and
-- member heart voting.

alter table if exists public.list_items
    add column if not exists normalized_place_key text;

-- Backfill normalized_place_key for pre-migration list items so public overlap
-- aggregation and indexed lookups include existing saves.
update public.list_items
set normalized_place_key = coalesce(
    case
        when nullif(btrim(coalesce(payload->>'google_place_id', payload->>'googlePlaceId', payload->>'googlePlaceID')), '') is not null
             and btrim(coalesce(payload->>'google_place_id', payload->>'googlePlaceId', payload->>'googlePlaceID')) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
             and btrim(coalesce(payload->>'google_place_id', payload->>'googlePlaceId', payload->>'googlePlaceID')) !~ '[[:space:]]'
        then 'gpid:' || lower(btrim(coalesce(payload->>'google_place_id', payload->>'googlePlaceId', payload->>'googlePlaceID')))
    end,
    case
        when nullif(btrim(coalesce(payload->>'location_provider', payload->>'locationProvider')), '') is not null
             and nullif(btrim(coalesce(payload->>'provider_place_id', payload->>'providerPlaceId', payload->>'providerPlaceID')), '') is not null
             and btrim(coalesce(payload->>'location_provider', payload->>'locationProvider')) !~ '[[:space:]]'
             and btrim(coalesce(payload->>'provider_place_id', payload->>'providerPlaceId', payload->>'providerPlaceID')) !~ '[[:space:]]'
        then 'prov:' || lower(btrim(coalesce(payload->>'location_provider', payload->>'locationProvider'))) || ':' || lower(btrim(coalesce(payload->>'provider_place_id', payload->>'providerPlaceId', payload->>'providerPlaceID')))
    end,
    case
        when nullif(btrim(regexp_replace(lower(coalesce(payload->>'name', payload->>'title', '')), '[^[:alnum:]]+', ' ', 'g')), '') is not null
             and coalesce(payload->>'latitude', payload->>'lat', '') ~ '^-?[0-9]+(\.[0-9]+)?$'
             and coalesce(payload->>'longitude', payload->>'lng', payload->>'lon', '') ~ '^-?[0-9]+(\.[0-9]+)?$'
             and abs((coalesce(payload->>'latitude', payload->>'lat'))::double precision) <= 90
             and abs((coalesce(payload->>'longitude', payload->>'lng', payload->>'lon'))::double precision) <= 180
             and not ((coalesce(payload->>'latitude', payload->>'lat'))::double precision = 0 and (coalesce(payload->>'longitude', payload->>'lng', payload->>'lon'))::double precision = 0)
        then 'loc:' || btrim(regexp_replace(lower(coalesce(payload->>'name', payload->>'title', '')), '[^[:alnum:]]+', ' ', 'g'))
             || '|' || to_char(round((coalesce(payload->>'latitude', payload->>'lat'))::numeric, 3), 'FM990.000')
             || '|' || to_char(case when round((coalesce(payload->>'longitude', payload->>'lng', payload->>'lon'))::numeric, 3) = -180 then 180 else round((coalesce(payload->>'longitude', payload->>'lng', payload->>'lon'))::numeric, 3) end, 'FM990.000')
    end,
    case
        when nullif(btrim(regexp_replace(lower(coalesce(payload->>'name', payload->>'title', '')), '[^[:alnum:]]+', ' ', 'g')), '') is not null
             and nullif(btrim(regexp_replace(lower(coalesce(payload->>'address', payload->>'subtitle', '')), '[^[:alnum:]]+', ' ', 'g')), '') is not null
        then 'addr:' || btrim(regexp_replace(lower(coalesce(payload->>'name', payload->>'title', '')), '[^[:alnum:]]+', ' ', 'g'))
             || '|' || btrim(regexp_replace(lower(coalesce(payload->>'address', payload->>'subtitle', '')), '[^[:alnum:]]+', ' ', 'g'))
    end
)
where normalized_place_key is null
  and payload is not null
  and jsonb_typeof(payload) = 'object';

create index if not exists idx_list_items_list_normalized_place_key
    on public.list_items(list_id, normalized_place_key)
    where normalized_place_key is not null;

create table if not exists public.list_item_votes (
    list_id uuid not null references public.lists(id) on delete cascade,
    list_item_id uuid not null references public.list_items(id) on delete cascade,
    user_id text not null references public.profiles(id) on delete cascade,
    created_at timestamptz not null default now(),
    primary key (list_item_id, user_id)
);

create index if not exists idx_list_item_votes_list_item
    on public.list_item_votes(list_id, list_item_id);

create index if not exists idx_list_item_votes_list_user
    on public.list_item_votes(list_id, user_id);

alter table public.list_item_votes enable row level security;
