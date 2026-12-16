-- Early-warning detector in DBeaver (connection: nhtsa-517016). Run one query at a time: Ctrl+Enter.

-- 1. How the detector works, on one vehicle: the Jeep Wrangler.
-- For each month: how far are complaints from the previous 12 months' normal?
-- normal = median, mad = median distance from it, so one extreme month can't hide the next ones.
-- 1.4826 puts the MAD on the same scale as a standard deviation. Flag a month when robust_z > 3.
with calendar as (
    select month
    from unnest(generate_date_array('2016-12-01', '2026-12-01', interval 1 month)) as month
),
wrangler as (
    select
        received_month,
        sum(complaints) as complaints
    from nhtsa_gold.gold_complaints_monthly
    where make = 'JEEP'
      and model = 'WRANGLER'
    group by received_month
),
monthly as (
    select
        calendar.month,
        coalesce(wrangler.complaints, 0) as complaints
    from calendar
    left join wrangler
        on calendar.month = wrangler.received_month
),
history as (
    select
        month,
        complaints,
        array_agg(complaints) over (order by month rows between 12 preceding and 1 preceding) as last_12
    from monthly
),
with_median as (
    select
        *,
        (select percentile_cont(c, 0.5) over () from unnest(last_12) as c limit 1) as normal
    from history
),
with_mad as (
    select
        *,
        (select percentile_cont(abs(c - normal), 0.5) over () from unnest(last_12) as c limit 1) as mad
    from with_median
)
select
    month,
    complaints,
    normal,
    mad,
    round((complaints - normal) / nullif(1.4826 * mad, 0), 1) as robust_z
from with_mad
where array_length(last_12) = 12
order by month desc;

-- 2. Every vehicle (dbt table). Does the Wrangler match query 1? The table adds two rules:
--    the MAD is at least 1, and an alert needs at least 20 complaints.
select received_month, complaints, normal_complaints, mad, z_score, is_alert
from nhtsa_gold.gold_complaints_alerts
where make = 'JEEP'
  and model = 'WRANGLER'
order by received_month desc;

-- 3. How many months and vehicles get an alert?
select
    countif(is_alert) as alert_months,
    count(distinct if(is_alert, concat(make, '|', model), null)) as alert_vehicles
from nhtsa_gold.gold_complaints_alerts;

-- 4. The biggest alerts of 2026.
select make, model, received_month, complaints, normal_complaints, z_score
from nhtsa_gold.gold_complaints_alerts
where is_alert
  and received_month >= '2026-01-01'
order by z_score desc
limit 15;

select
    component,
    count(distinct odi_number) as complaints
from nhtsa_staging.stg_complaints
where complaint_make = 'FORD'
  and complaint_model = 'BRONCO SPORT'
  and date_received >= '2026-12-01'
group by component
order by complaints desc;

select
    date_trunc(fail_date, month) as fail_month,
    count(distinct odi_number) as complaints
from nhtsa_staging.stg_complaints
where complaint_make = 'FORD'
  and complaint_model = 'BRONCO SPORT'
  and date_received >= '2026-12-01'
group by fail_month
order by fail_month desc;
