-- Additive, idempotent migration for L0 cross-user public social URL extraction cache.
-- Stores ONLY extracted venue evidence keyed by (sha256(canonicalSourceURL), sha256(model+prompt)).
-- Never stores user_id, capture_id, private notes, or raw tracking URLs.
begin;

create table if not exists public_url_extraction_cache (
  source_key text not null check (source_key ~ '^[a-f0-9]{64}$'),
  input_key text not null check (input_key ~ '^[a-f0-9]{64}$'),
  extracted jsonb not null check (octet_length(extracted::text) <= 65536),
  expires_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (source_key, input_key)
);

alter table public_url_extraction_cache enable row level security;

create index if not exists idx_public_url_extraction_cache_expires
  on public_url_extraction_cache (expires_at);

commit;
