-- Apply after shared-posts.sql, before deploying the API. Never infer an
-- endorsement from a private visit, old star rating, or shared-list activity.
alter table friend_restaurant_ratings
  add column if not exists recommended boolean not null default false;

-- Withdrawals via older clients and the legacy rating API also revoke consent.
create or replace function clear_withdrawn_recommendation() returns trigger
language plpgsql as $$
begin
  if new.shared_at is null then new.recommended := false; end if;
  return new;
end $$;
create or replace trigger clear_withdrawn_recommendation
  before insert or update on friend_restaurant_ratings
  for each row execute function clear_withdrawn_recommendation();
