-- Gross production conversions per original subscription, grouped by UTC trial day.
-- Wait for the full 30-day window before including either side of the ratio.
with trials as (
  select to_char(to_timestamp(trial_started_ms / 1000.0) at time zone 'UTC', 'YYYY-MM-DD') as trial_day,
         trial_started_ms + 2592000000 <= extract(epoch from now()) * 1000 as mature,
         first_paid_renewal_ms >= trial_ends_ms and
         first_paid_renewal_ms < trial_started_ms + 2592000000 as converted
  from subscription_entitlements
  where environment = 'Production' and trial_started_ms is not null and trial_ends_ms is not null
)
select trial_day, count(*)::int as trial_started,
       (count(*) filter (where converted))::int as conversions_observed,
       (count(*) filter (where mature))::int as mature_trials,
       (count(*) filter (where mature and converted))::int as trial_converted_to_paid
from trials group by trial_day order by trial_day;
