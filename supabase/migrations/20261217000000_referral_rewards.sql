-- Referral Rewards (5-invite cap, +10 saved places & +2 daily AI per invite, both sides)
-- Backend service-role only: browser roles (anon/authenticated/public) have zero access.

create table if not exists public.referral_codes (
  user_id text primary key references public.profiles(id) on delete cascade,
  code text not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.referral_redemptions (
  redeemer_user_id text primary key references public.profiles(id) on delete cascade,
  inviter_user_id text not null references public.profiles(id) on delete cascade,
  code text not null,
  created_at timestamptz not null default now(),
  constraint referral_no_self_redeem check (redeemer_user_id <> inviter_user_id)
);

create index if not exists idx_referral_redemptions_inviter_user_id
  on public.referral_redemptions (inviter_user_id, created_at desc);

alter table public.referral_codes enable row level security;
alter table public.referral_redemptions enable row level security;

revoke all on table public.referral_codes from public, anon, authenticated;
revoke all on table public.referral_redemptions from public, anon, authenticated;
