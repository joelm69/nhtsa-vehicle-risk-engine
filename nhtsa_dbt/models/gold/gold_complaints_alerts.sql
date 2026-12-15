-- One row = one make, model and month received, from the vehicle's 13th month onwards.
-- Compares each month with the vehicle's previous 12 months. An alert means "look into this",
-- not "this is a defect": news coverage can also raise complaints.
-- Counts only complaints that don't mention a recall: owners reacting to a recall that already
-- exists made most alerts follow the recall instead of warning before it.
with monthly as (
    select
        make, model, received_month,
        sum(complaints_without_recall_mention) as complaints,
        sum(complaints)                        as all_complaints
    from {{ ref('gold_complaints_monthly') }}
    group by 1, 2, 3
),
first_months as (
    select make, model, min(received_month) as first_month
    from monthly
    group by 1, 2
),
-- Months without complaints have no row in the monthly table, so add them back as 0
calendar as (
    select make, model, received_month
    from first_months,
         unnest(generate_date_array(
             first_month, (select max(received_month) from monthly), interval 1 month
         )) as received_month
),
history as (
    select
        make,
        model,
        received_month,
        coalesce(monthly.complaints, 0) as complaints,
        coalesce(monthly.all_complaints, 0) as all_complaints,
        -- Stops at the month before: a spike must not be part of its own "normal"
        array_agg(coalesce(monthly.complaints, 0)) over (
            partition by make, model order by received_month
            rows between 12 preceding and 1 preceding
        ) as last_12
    from calendar
    left join monthly using (make, model, received_month)
),
-- Median and MAD, not average and standard deviation: one huge month would hide the next ones
with_median as (
    select
        *,
        (select percentile_cont(c, 0.5) over () from unnest(last_12) as c limit 1) as normal_complaints
    from history
    where array_length(last_12) = 12
),
with_mad as (
    select
        *,
        (select percentile_cont(abs(c - normal_complaints), 0.5) over ()
         from unnest(last_12) as c limit 1) as mad
    from with_median
),
scored as (
    select
        *,
        -- 1.4826 puts the MAD on a standard deviation's scale. At least 1, so it never divides by 0
        (complaints - normal_complaints) / (1.4826 * greatest(mad, 1)) as z_score
    from with_mad
)
select
    make,
    model,
    received_month,
    complaints,
    normal_complaints,
    mad,
    round(z_score, 1)                    as z_score,
    z_score > 3 and complaints >= 20     as is_alert,  -- minimum of 20 (user decision 2026-12-14)
    all_complaints                                     -- including those that mention a recall
from scored
