-- Additive idempotent migration for collaborative list overlap detection and
-- member heart voting.

alter table if exists public.list_items
    add column if not exists normalized_place_key text;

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
