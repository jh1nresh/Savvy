-- Additive idempotent migration for async Share Extension background parse jobs
-- and per-user APNs device push tokens.
-- Preserves explicit user confirmation: async jobs land candidates as
-- 'ready_for_review' in result_payload and never auto-commit to places.

create table if not exists public.share_extension_async_jobs (
    id uuid primary key default gen_random_uuid(),
    user_id text not null references public.profiles(id) on delete cascade,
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

alter table public.share_extension_async_jobs
    add column if not exists owner_subject text;
alter table public.share_extension_async_jobs
    add column if not exists ocr_text text;
alter table public.share_extension_async_jobs
    add column if not exists lease_expires_at timestamptz;

create index if not exists idx_share_extension_async_jobs_user_created
    on public.share_extension_async_jobs(user_id, created_at desc);

create unique index if not exists idx_share_extension_async_jobs_user_idempotency
    on public.share_extension_async_jobs(user_id, idempotency_key)
    where idempotency_key is not null;

create index if not exists idx_share_extension_async_jobs_user_request_hash
    on public.share_extension_async_jobs(user_id, request_hash, created_at desc);

create index if not exists idx_share_extension_async_jobs_recoverable
    on public.share_extension_async_jobs(status, lease_expires_at, updated_at)
    where status in ('queued', 'processing');

create table if not exists public.device_push_tokens (
    user_id text not null references public.profiles(id) on delete cascade,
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
    on public.device_push_tokens(user_id);

alter table public.share_extension_async_jobs enable row level security;
alter table public.device_push_tokens enable row level security;
