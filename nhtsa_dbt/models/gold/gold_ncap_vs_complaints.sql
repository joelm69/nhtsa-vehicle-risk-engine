-- One row = one NCAP-rated make, model and model year in the window, with its crash-test results
-- and its complaints. Lab safety vs real-world complaints: same complaint measures as severity.
-- Variants (2WD/4WD, body styles) are collapsed to the WORST result, so a model year is never
-- rated better than its weakest version; `variants` and `stars_vary` show where that mattered.
-- Complaint columns are null (not 0) when the name didn't match any complaint: unknown, not safe.
-- Shares are sum(x) / sum(complaints): a share of complaints, not a rate per car on the road.
with ncap as (
    select
        make_key,
        model_key,
        model_year,
        min(ncap_make)                              as make,
        min(ncap_model)                             as model,
        count(*)                                    as variants,
        min(overall_stars)                          as overall_stars,      -- worst variant
        min(overall_stars) != max(overall_stars)    as stars_vary,
        min(frontal_stars)                          as frontal_stars,
        min(side_stars)                             as side_stars,
        min(rollover_stars)                         as rollover_stars,
        max(rollover_risk)                          as rollover_risk,      -- worst variant
        -- automatic emergency braking standard on every variant that reports it
        logical_and(auto_emergency_braking = 'Standard') as aeb_standard,
        min(body_type)                              as body_type           -- 4 model years have two: first alphabetically
    from {{ ref('stg_ncap') }}
    where overall_stars is not null
      and model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                         and {{ var('latest_model_year') }}
    group by 1, 2, 3
),
complaints as (
    -- one row per key BEFORE the join, so no complaint can be counted twice
    select
        regexp_replace(make, r'[^A-Z0-9]', '')      as make_key,
        regexp_replace(model, r'[^A-Z0-9]', '')     as model_key,
        model_year,
        sum(complaints)                             as complaints,
        sum(crashes)                                as crashes,
        sum(fires)                                  as fires,
        sum(complaints_with_injuries)               as complaints_with_injuries,
        sum(complaints_with_deaths)                 as complaints_with_deaths
    from {{ ref('gold_complaints_monthly') }}
    group by 1, 2, 3
)
select
    n.make,
    n.model,
    n.model_year,
    n.variants,
    n.overall_stars,
    n.stars_vary,
    n.frontal_stars,
    n.side_stars,
    n.rollover_stars,
    n.rollover_risk,
    n.aeb_standard,
    c.complaints is not null                        as matched_complaints,
    c.complaints,
    c.crashes,
    c.fires,
    c.complaints_with_injuries,
    c.complaints_with_deaths,
    n.body_type                                     -- the main confounder for rollover risk and crash share
from ncap n
left join complaints c using (make_key, model_key, model_year)
