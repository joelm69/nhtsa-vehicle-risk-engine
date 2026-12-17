-- The portfolio page wraps the numbers in gold_page_stats in sentences. The numbers update every
-- week; the sentences don't. Each row returned here is a sentence that is no longer true, so
-- reword it on the page (joel_portfolio/pages/nhtsa_vehicle_risk.py). Warns instead of failing:
-- the data is fine, only the wording is stale.
{{ config(severity='warn') }}

with s as (
    select stat_key, value from {{ ref('gold_page_stats') }}
),
v as (
    select
        (select value from s where stat_key = 'strong_spikes_p_value')            as p,
        (select value from s where stat_key = 'pct_spikes_early_warning')         as spikes_ew,
        (select value from s where stat_key = 'pct_ordinary_early_warning')       as ordinary_ew,
        (select value from s where stat_key = 'ev_crash_pct')                     as ev_crash,
        (select value from s where stat_key = 'hybrid_crash_pct')                 as hybrid_crash,
        (select value from s where stat_key = 'diesel_crash_pct')                 as diesel_crash,
        (select value from s where stat_key = 'petrol_crash_pct')                 as petrol_crash,
        (select value from s where stat_key = 'ev_fire_pct')                      as ev_fire,
        (select value from s where stat_key = 'hybrid_fire_pct')                  as hybrid_fire,
        (select value from s where stat_key = 'diesel_fire_pct')                  as diesel_fire,
        (select value from s where stat_key = 'petrol_fire_pct')                  as petrol_fire,
        (select value from s where stat_key = 'ev_death_pct')                     as ev_death,
        (select value from s where stat_key = 'hybrid_death_pct')                 as hybrid_death,
        (select value from s where stat_key = 'diesel_death_pct')                 as diesel_death,
        (select value from s where stat_key = 'petrol_death_pct')                 as petrol_death,
        (select value from s where stat_key = 'model_years')                      as years,
        (select value from s where stat_key = 'years_ev_crash_higher')            as years_crash,
        (select value from s where stat_key = 'segments')                         as segments,
        (select value from s where stat_key = 'max_r2_pct')                       as max_r2
)
-- A missing or null number makes every comparison below null, so they would all pass unchecked
select 'A page number is missing or null: the checks below cannot run' as stale_claim from v
where p is null or spikes_ew is null or ordinary_ew is null
   or ev_crash is null or hybrid_crash is null or diesel_crash is null or petrol_crash is null
   or ev_fire is null or hybrid_fire is null or diesel_fire is null or petrol_fire is null
   or ev_death is null or hybrid_death is null or diesel_death is null or petrol_death is null
   or years is null or years_crash is null or segments is null or max_r2 is null
union all
select 'Finding 5: "not significantly better" needs p > 0.05' from v where p <= 0.05
union all
select 'Finding 5: "the same as ordinary months" needs the two shares within 3 points' from v where abs(spikes_ew - ordinary_ew) > 3
union all
select 'Finding 6: "none is worst on every measure" needs a different leader on some outcome' from v
where greatest(ev_crash, hybrid_crash, diesel_crash, petrol_crash) = ev_crash
  and greatest(ev_fire, hybrid_fire, diesel_fire, petrol_fire) = ev_fire
  and greatest(ev_death, hybrid_death, diesel_death, petrol_death) = ev_death
union all
select 'Finding 6: crash list order is EV > hybrid > diesel > petrol' from v
where not (ev_crash > hybrid_crash and hybrid_crash > diesel_crash and diesel_crash > petrol_crash)
union all
select 'Finding 6: fire list order is diesel > petrol > hybrid > EV' from v
where not (diesel_fire > petrol_fire and petrol_fire > hybrid_fire and hybrid_fire > ev_fire)
union all
select 'Finding 6: death list order is diesel > EV > hybrid and petrol' from v
where not (diesel_death > ev_death and ev_death > greatest(hybrid_death, petrol_death))
union all
select 'Finding 6: "crashes more in every model year" needs EV above petrol in all years' from v where years_crash < years
union all
select 'Finding 4 and tiles: the page names four segments' from v where segments != 4
union all
select 'Finding 3: "model year explains very little" needs R² under 25%' from v where max_r2 >= 25
