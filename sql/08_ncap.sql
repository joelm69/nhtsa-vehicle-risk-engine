-- NCAP stars vs complaints: do better crash-test ratings go with fewer serious complaints?
-- A share of complaints, not crashes per car on the road (no sales or registration counts).
-- One row in gold_ncap_vs_complaints = one rated make, model and model year (worst variant).

-- Query 1: every star group, every measure, including the rows that matched no complaints
select
    overall_stars,
    count(*)                                                        as model_years,
    countif(not matched_complaints)                                 as unmatched_model_years,
    sum(complaints)                                                 as complaints,
    round(100 * safe_divide(sum(crashes), sum(complaints)), 2)                  as crash_pct,
    round(100 * safe_divide(sum(fires), sum(complaints)), 2)                    as fire_pct,
    round(100 * safe_divide(sum(complaints_with_injuries), sum(complaints)), 2) as injury_pct,
    round(100 * safe_divide(sum(complaints_with_deaths), sum(complaints)), 3)   as death_pct
from nhtsa_gold.gold_ncap_vs_complaints
group by 1
order by 1;

-- Query 2: two-proportion z-test, 4-star vs 5-star, one row per outcome
-- (1-3 stars left out: about 1% of rated model years, too few to test)
with counts as (
    select
        sum(if(overall_stars = 4, complaints, 0))  as n1,
        sum(if(overall_stars = 5, complaints, 0))  as n2,
        [
            struct('crash'  as outcome, sum(if(overall_stars = 4, crashes, 0)) as x1,
                                        sum(if(overall_stars = 5, crashes, 0)) as x2),
            struct('fire',   sum(if(overall_stars = 4, fires, 0)),
                             sum(if(overall_stars = 5, fires, 0))),
            struct('injury', sum(if(overall_stars = 4, complaints_with_injuries, 0)),
                             sum(if(overall_stars = 5, complaints_with_injuries, 0))),
            struct('death',  sum(if(overall_stars = 4, complaints_with_deaths, 0)),
                             sum(if(overall_stars = 5, complaints_with_deaths, 0)))
        ] as outcomes
    from nhtsa_gold.gold_ncap_vs_complaints
    where matched_complaints
),
z as (
    select
        o.outcome, o.x1, n1, o.x2, n2,
        safe_divide(o.x1 / n1 - o.x2 / n2,
            sqrt(((o.x1 + o.x2) / (n1 + n2)) * (1 - (o.x1 + o.x2) / (n1 + n2)) * (1 / n1 + 1 / n2))) as z_score
    from counts, unnest(outcomes) as o
)
select
    outcome,
    x1, n1, round(100 * x1 / n1, 3) as four_star_pct,
    x2, n2, round(100 * x2 / n2, 3) as five_star_pct,
    round(z_score, 2)               as z_score,
    -- |z| > 1.96 means p < 0.05, |z| > 3.29 means p < 0.001
    abs(z_score) > 1.96             as significant_at_5pct
from z
order by outcome;

-- Query 3: rollover risk in four equal groups (quartiles), same measures
-- Rollover risk = NHTSA's estimated chance of rollover in a single-vehicle crash (worst variant)
with q as (
    select *, ntile(4) over (order by rollover_risk) as risk_quartile
    from nhtsa_gold.gold_ncap_vs_complaints
    where matched_complaints
      and rollover_risk is not null
)
select
    risk_quartile,                                                  -- 1 = lowest risk
    count(*)                                                        as model_years,
    round(100 * min(rollover_risk), 1)                              as min_risk_pct,
    round(100 * max(rollover_risk), 1)                              as max_risk_pct,
    sum(complaints)                                                 as complaints,
    round(100 * safe_divide(sum(crashes), sum(complaints)), 2)                  as crash_pct,
    round(100 * safe_divide(sum(fires), sum(complaints)), 2)                    as fire_pct,
    round(100 * safe_divide(sum(complaints_with_injuries), sum(complaints)), 2) as injury_pct,
    round(100 * safe_divide(sum(complaints_with_deaths), sum(complaints)), 3)   as death_pct
from q
group by 1
order by 1;

-- Query 4: body type confounder. Is the rollover pattern real, or sedans vs trucks?
-- Split rollover risk into low / high half WITHIN each body type, then compare inside each type.
-- vehicle_class is blank on most newer rows, so fall back to body_style.
with body as (
    select
        make_key, model_key, model_year,
        min(coalesce(vehicle_class, case
            when upper(body_style) like '%PU/%'                 then 'TRUCK'
            when upper(body_style) like '%SUV%'                 then 'SUV'
            when regexp_contains(upper(body_style), r'^(VAN|PV|MV|WAGON)') then 'VAN'
            else 'PASSENGER CAR' end))                          as body_type   -- 4 model years have 2 types: take first
    from nhtsa_staging.stg_ncap
    where overall_stars is not null
    group by 1, 2, 3
),
g as (
    select g.*, b.body_type,
           ntile(2) over (partition by b.body_type order by g.rollover_risk) as risk_half   -- 1 = lower risk
    from nhtsa_gold.gold_ncap_vs_complaints g
    join body b
      on b.make_key  = regexp_replace(g.make, r'[^A-Z0-9]', '')
     and b.model_key = regexp_replace(g.model, r'[^A-Z0-9]', '')
     and b.model_year = g.model_year
    where g.matched_complaints
      and g.rollover_risk is not null
)
select
    body_type,
    risk_half,
    count(*)                                                        as model_years,
    round(100 * min(rollover_risk), 1)                              as min_risk_pct,
    round(100 * max(rollover_risk), 1)                              as max_risk_pct,
    sum(complaints)                                                 as complaints,
    round(100 * safe_divide(sum(crashes), sum(complaints)), 2)                  as crash_pct,
    round(100 * safe_divide(sum(fires), sum(complaints)), 2)                    as fire_pct,
    round(100 * safe_divide(sum(complaints_with_injuries), sum(complaints)), 2) as injury_pct,
    round(100 * safe_divide(sum(complaints_with_deaths), sum(complaints)), 3)   as death_pct
from g
group by 1, 2
order by 1, 2;
