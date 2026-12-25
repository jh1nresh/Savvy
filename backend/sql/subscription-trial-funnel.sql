-- Optional analytics only. No inferred backfill from access status or arrival time.
alter table subscription_entitlements add column if not exists trial_started_ms bigint;
alter table subscription_entitlements add column if not exists trial_ends_ms bigint;
alter table subscription_entitlements add column if not exists first_paid_renewal_ms bigint;
alter table pending_subscription_notifications add column if not exists trial_started_ms bigint;
alter table pending_subscription_notifications add column if not exists trial_ends_ms bigint;
alter table pending_subscription_notifications add column if not exists first_paid_renewal_ms bigint;
