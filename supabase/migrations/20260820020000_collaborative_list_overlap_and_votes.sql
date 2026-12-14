-- Additive idempotent migration for collaborative list overlap detection and
-- member heart voting.

alter table if exists public.list_items
    add column if not exists normalized_place_key text;

-- Backfill normalized_place_key only for unambiguous precedence-1 google_place_id
-- payloads (exact match to runtime deriveNormalizedPlaceKey). Legacy rows without
-- an explicit google_place_id stay NULL so runtime NFKD/Unicode normalization
-- produces identical keys across enrichListItemRows and formatPublicListPreview.
update public.list_items
set normalized_place_key = 'gpid:' || lower(btrim(coalesce(
    payload->>'google_place_id',
    payload->>'googlePlaceId',
    payload->>'googlePlaceID'
)))
where normalized_place_key is null
  and payload is not null
  and jsonb_typeof(payload) = 'object'
  and nullif(btrim(coalesce(
      payload->>'google_place_id',
      payload->>'googlePlaceId',
      payload->>'googlePlaceID'
  )), '') is not null
  and char_length(btrim(coalesce(
      payload->>'google_place_id',
      payload->>'googlePlaceId',
      payload->>'googlePlaceID'
  ))) <= 256
  and btrim(coalesce(
      payload->>'google_place_id',
      payload->>'googlePlaceId',
      payload->>'googlePlaceID'
  )) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
  and btrim(coalesce(
      payload->>'google_place_id',
      payload->>'googlePlaceId',
      payload->>'googlePlaceID'
  )) !~ E'[\\x00-\\x1f\\x7f[:space:]]';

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
