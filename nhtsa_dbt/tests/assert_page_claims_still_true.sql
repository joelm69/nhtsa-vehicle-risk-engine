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
        (select value from s where stat_key = 'max_r2_pct')                       as max_r2,
        (select value from s where stat_key = 'pct_rated_4_or_5_stars')           as pct_4_5,
        (select value from s where stat_key = 'four_star_crash_pct')              as crash4,
        (select value from s where stat_key = 'five_star_crash_pct')              as crash5,
        (select value from s where stat_key = 'four_star_injury_pct')             as injury4,
        (select value from s where stat_key = 'five_star_injury_pct')             as injury5,
        (select value from s where stat_key = 'four_star_fire_pct')               as fire4,
        (select value from s where stat_key = 'five_star_fire_pct')               as fire5,
        (select value from s where stat_key = 'four_star_death_pct')              as death4,
        (select value from s where stat_key = 'five_star_death_pct')              as death5,
        (select value from s where stat_key = 'ncap_car_crash_pct')               as car_crash,
        (select value from s where stat_key = 'ncap_truck_crash_pct')             as truck_crash,
        (select value from s where stat_key = 'ncap_max_rollover_gap')            as rollover_gap,
        (select value from s where stat_key = 'fars_us_rate')                     as fars_us_rate,
        (select value from s where stat_key = 'fars_top_rate')                    as fars_top_rate,
        (select value from s where stat_key = 'pct_hotspot_pedestrian')           as hot_ped,
        (select value from s where stat_key = 'pct_urban_pedestrian')             as urban_ped,
        (select value from s where stat_key = 'pct_hotspot_dark')                 as hot_dark,
        (select value from s where stat_key = 'pct_urban_dark')                   as urban_dark,
        (select value from s where stat_key = 'pct_truck_car')                    as truck_car,
        (select value from s where stat_key = 'pct_pickup_car')                   as pickup_car,
        (select value from s where stat_key = 'pct_suv_car')                      as suv_car,
        (select value from s where stat_key = 'pct_pickup_car_drivers')           as pickup_car_drivers,
        (select value from s where stat_key = 'pct_motorcycle_side')              as motorcycle_side,
        -- the page names states, which gold_page_stats can't hold as numbers
        (select state_name from {{ ref('gold_fars_state_year') }} group by state_name
          order by sum(deaths) / sum(population) desc limit 1)                    as fars_top_state,
        (select state_name from {{ ref('gold_fars_state_year') }} group by state_name
          order by sum(deaths) desc limit 1)                                      as fars_most_deaths_state
)
-- A missing or null number makes every comparison below null, so they would all pass unchecked
select 'A page number is missing or null: the checks below cannot run' as stale_claim from v
where p is null or spikes_ew is null or ordinary_ew is null
   or ev_crash is null or hybrid_crash is null or diesel_crash is null or petrol_crash is null
   or ev_fire is null or hybrid_fire is null or diesel_fire is null or petrol_fire is null
   or ev_death is null or hybrid_death is null or diesel_death is null or petrol_death is null
   or years is null or years_crash is null or segments is null or max_r2 is null
   or pct_4_5 is null or crash4 is null or crash5 is null or injury4 is null or injury5 is null
   or fire4 is null or fire5 is null or death4 is null or death5 is null
   or fars_us_rate is null or fars_top_rate is null or hot_ped is null or urban_ped is null
   or hot_dark is null or urban_dark is null
   or truck_car is null or pickup_car is null or suv_car is null or pickup_car_drivers is null or motorcycle_side is null
   or car_crash is null or truck_crash is null or rollover_gap is null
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
union all
select 'Finding 8: "almost the same share" needs 4-star and 5-star within 0.5 points on every outcome' from v
where greatest(abs(crash4 - crash5), abs(injury4 - injury5), abs(fire4 - fire5), abs(death4 - death5)) >= 0.5
union all
select 'Finding 8: "stars can barely tell cars apart" needs 90%+ of rated cars at 4 or 5 stars' from v where pct_4_5 < 90
union all
select 'Finding 8: "body type matters more" needs the car-truck gap bigger than any rollover gap' from v
where car_crash - truck_crash <= rollover_gap
union all
select 'Finding 9: the page names Mississippi as the highest rate per 100k people' from v
where fars_top_state != 'Mississippi'
union all
select 'Finding 9: the page names California as the state with the most deaths' from v
where fars_most_deaths_state != 'California'
union all
select 'Finding 9: "about twice the US rate" needs the top state at 1.8x to 2.2x the US rate' from v
where fars_top_rate / fars_us_rate not between 1.8 and 2.2
union all
select 'Finding 9: hotspots must stay more pedestrian and more after-dark than urban crashes overall' from v
where hot_ped <= urban_ped or hot_dark <= urban_dark
union all
select 'Finding 10: "about 8 in 10 of the dead were in the car" needs the pickup-car share at 75% to 85%' from v
where pickup_car not between 75 and 85
union all
select 'Finding 10: most of the dead are in the car for trucks, pickups and SUVs, in that order; nearly all on the motorcycle' from v
where not (truck_car > pickup_car and pickup_car > suv_car and suv_car > 50 and motorcycle_side > 95)
union all
select 'Finding 10: "passengers don\'t explain it" needs the drivers-only share within 3 points' from v
where abs(pickup_car - pickup_car_drivers) > 3
