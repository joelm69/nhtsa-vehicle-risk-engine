-- Every number quoted on the portfolio page, one row each, so the page updates with the weekly run.
-- `display` is the text the page shows; `value` is the raw number for checks.
-- The sentences around these numbers are guarded by tests/assert_page_claims_still_true.sql.
with specs as (
    select * from {{ ref('gold_vehicle_specs') }}
),
weight_gap as (
    -- BEV minus ICE average curb weight within each body class with at least 20 of each
    select
        avg(if(powertrain_group = 'BEV', curb_weight_lb, null))
          - avg(if(powertrain_group = 'ICE', curb_weight_lb, null)) as gap
    from specs
    group by body_class
    having countif(powertrain_group = 'BEV' and curb_weight_lb is not null) >= 20
       and countif(powertrain_group = 'ICE' and curb_weight_lb is not null) >= 20
),
r2_by_powertrain as (
    -- how much of the variation in weight model year explains, per powertrain (CORR squared)
    select pow(corr(curb_weight_lb, model_year), 2) as r2
    from specs
    where curb_weight_lb is not null
      and powertrain_group in ('BEV', 'Hybrid', 'ICE')   -- the three groups the weight chart compares
    group by powertrain_group
),
outcomes as (
    -- alerts vs ordinary busy months, only months whose outcome is known
    select
        countif(is_alert and outcome = 'early_warning')                       as x_alert,
        countif(is_alert)                                                     as n_alert,
        countif(not is_alert and outcome = 'early_warning')                   as x_ordinary,
        countif(not is_alert)                                                 as n_ordinary,
        countif(is_alert and z_score >= 10 and outcome = 'early_warning')     as x_strong,
        countif(is_alert and z_score >= 10)                                   as n_strong
    from {{ ref('gold_alerts_vs_recalls') }}
    where outcome != 'too_recent'
),
z_test as (
    -- two-proportion z-test: strongest alerts vs ordinary months
    select *,
        -- safe_divide: an empty group gives null (the claim test warns) instead of failing the whole run
        abs(safe_divide(safe_divide(x_strong, n_strong) - safe_divide(x_ordinary, n_ordinary),
                        sqrt(pooled * (1 - pooled) * (safe_divide(1, n_strong) + safe_divide(1, n_ordinary))))) as z
    from (select *, safe_divide(x_strong + x_ordinary, n_strong + n_ordinary) as pooled from outcomes)
),
p_value as (
    -- BigQuery has no normal-curve function: Zelen & Severo approximation (error < 1e-7)
    select *,
        2 * exp(-z * z / 2) / sqrt(2 * acos(-1))
          * (0.319381530 * t - 0.356563782 * pow(t, 2) + 1.781477937 * pow(t, 3)
             - 1.821255978 * pow(t, 4) + 1.330274429 * pow(t, 5)) as p
    from (select *, 1 / (1 + 0.2316419 * z) as t from z_test)
),
severity as (
    select
        powertrain,
        100 * safe_divide(sum(crashes), sum(complaints))                as crash_pct,
        100 * safe_divide(sum(fires), sum(complaints))                  as fire_pct,
        100 * safe_divide(sum(complaints_with_deaths), sum(complaints)) as death_pct
    from {{ ref('gold_severity_by_powertrain') }}
    group by powertrain
),
ev_vs_petrol_by_year as (
    select
        model_year,
        sum(if(powertrain = 'BEV', crashes, 0)) / nullif(sum(if(powertrain = 'BEV', complaints, 0)), 0)
          > sum(if(powertrain = 'ICE', crashes, 0)) / nullif(sum(if(powertrain = 'ICE', complaints, 0)), 0) as ev_crash_higher,
        sum(if(powertrain = 'BEV', fires, 0)) / nullif(sum(if(powertrain = 'BEV', complaints, 0)), 0)
          < sum(if(powertrain = 'ICE', fires, 0)) / nullif(sum(if(powertrain = 'ICE', complaints, 0)), 0)   as ev_fire_lower
    from {{ ref('gold_severity_by_powertrain') }}
    group by model_year
),
ncap as (
    select * from {{ ref('gold_ncap_vs_complaints') }} where matched_complaints
),
ncap_by_stars as (
    select
        overall_stars,
        100 * safe_divide(sum(crashes), sum(complaints))                  as crash_pct,
        100 * safe_divide(sum(fires), sum(complaints))                    as fire_pct,
        100 * safe_divide(sum(complaints_with_injuries), sum(complaints)) as injury_pct,
        100 * safe_divide(sum(complaints_with_deaths), sum(complaints))   as death_pct
    from ncap
    group by overall_stars
),
ncap_by_body_half as (
    -- the Tableau chart: each body type split at its own median rollover risk
    select body_type, rollover_risk <= med as lower_half,
           100 * safe_divide(sum(crashes), sum(complaints)) as crash_pct
    from (select *, percentile_cont(rollover_risk, 0.5) over (partition by body_type) as med
          from ncap where rollover_risk is not null)
    group by 1, 2
),
-- FARS: multi-year rates are sum(deaths) / sum(population), never the average of yearly rates
fars_states as (
    select state_name, sum(deaths) / sum(population) * 100000 as rate
    from {{ ref('gold_fars_state_year') }}
    group by state_name
),
fars_urban as (
    select
        100 * countif(pedestrians > 0) / count(*)                 as ped_pct,
        100 * countif(light_condition like 'Dark%') / count(*)    as dark_pct
    from {{ ref('stg_fars_accident') }}
    where rural_urban = 'Urban'
),
fars_hot as (
    select
        count(*)                                                  as hotspots,
        sum(pedestrian_crash_pct * crashes) / sum(crashes)        as ped_pct,
        sum(dark_crash_pct * crashes) / sum(crashes)              as dark_pct
    from {{ ref('gold_fars_hotspots') }}
),
collisions as (
    -- share of the dead who were in the car when each type hit a car (fatal two-vehicle crashes)
    select
        vehicle_type,
        100 * sum(other_deaths) / sum(deaths + other_deaths)                      as car_pct,
        100 * sum(other_driver_deaths) / sum(driver_deaths + other_driver_deaths) as car_driver_pct
    from {{ ref('gold_fars_collision_matrix') }}
    where other_vehicle_type = 'Car'
    group by vehicle_type
),
stats as (
    -- distinct ODI numbers, vehicles only: raw has one row per faulty part, plus tyres and child seats
    select 'complaints_loaded' as stat_key, (select count(distinct odi_number) from {{ ref('stg_complaints') }}) as value
    union all select 'vehicles_decoded',  (select count(*) from specs)
    union all select 'makes_decoded',     (select count(distinct make) from specs)
    union all select 'plants',            (select count(distinct concat(plant_city, '|', plant_country)) from specs where plant_city is not null)
    union all select 'plant_countries',   (select count(distinct plant_country) from specs where plant_country is not null)
    union all select 'pct_us_built',      (select 100 * safe_divide(countif(plant_country = 'United States'), countif(plant_country is not null)) from specs)
    union all select 'segments',          (select count(distinct vehicle_segment) from {{ ref('gold_vehicle_segments') }})
    union all select 'pct_heavy_pickups_bev', (
        select 100 * safe_divide(countif(v.powertrain_group = 'BEV'), count(*))
        from {{ ref('gold_vehicle_segments') }} s join specs v using (vin)
        where s.vehicle_segment = 'Heavy-duty pickups')
    union all select 'ev_weight_gap_min', (select min(gap) from weight_gap)
    union all select 'ev_weight_gap_max', (select max(gap) from weight_gap)
    union all select 'max_r2_pct',        (select 100 * max(r2) from r2_by_powertrain)
    union all select 'vehicle_recalls',   (select count(*) from {{ ref('stg_recalls') }})
    union all select 'complaint_spikes',  (select countif(is_alert) from {{ ref('gold_complaints_alerts') }})
    union all select 'spike_vehicles',    (select count(distinct concat(make, '|', model)) from {{ ref('gold_complaints_alerts') }} where is_alert)
    union all select 'pct_spikes_early_warning',    (select 100 * safe_divide(x_alert, n_alert) from outcomes)
    union all select 'pct_ordinary_early_warning',  (select 100 * safe_divide(x_ordinary, n_ordinary) from outcomes)
    union all select 'pct_strong_spikes_early_warning', (select 100 * safe_divide(x_strong, n_strong) from outcomes)
    union all select 'strong_spikes_p_value', (select p from p_value)
    union all select 'ev_crash_pct',      (select crash_pct from severity where powertrain = 'BEV')
    union all select 'hybrid_crash_pct',  (select crash_pct from severity where powertrain = 'Hybrid')
    union all select 'diesel_crash_pct',  (select crash_pct from severity where powertrain = 'Diesel')
    union all select 'petrol_crash_pct',  (select crash_pct from severity where powertrain = 'ICE')
    union all select 'ev_fire_pct',       (select fire_pct from severity where powertrain = 'BEV')
    union all select 'hybrid_fire_pct',   (select fire_pct from severity where powertrain = 'Hybrid')
    union all select 'diesel_fire_pct',   (select fire_pct from severity where powertrain = 'Diesel')
    union all select 'petrol_fire_pct',   (select fire_pct from severity where powertrain = 'ICE')
    union all select 'ev_death_pct',      (select death_pct from severity where powertrain = 'BEV')
    union all select 'hybrid_death_pct',  (select death_pct from severity where powertrain = 'Hybrid')
    union all select 'diesel_death_pct',  (select death_pct from severity where powertrain = 'Diesel')
    union all select 'petrol_death_pct',  (select death_pct from severity where powertrain = 'ICE')
    union all select 'pct_unmatched_complaints', (
        select 100 * safe_divide(sum(if(powertrain = 'Unmatched', complaints, 0)), sum(complaints))
        from {{ ref('gold_severity_by_powertrain') }})
    union all select 'model_years',       (select count(*) from ev_vs_petrol_by_year)
    union all select 'first_model_year',  (select min(model_year) from ev_vs_petrol_by_year)
    union all select 'last_model_year',   (select max(model_year) from ev_vs_petrol_by_year)
    union all select 'years_ev_crash_higher', (select countif(ev_crash_higher) from ev_vs_petrol_by_year)
    union all select 'years_ev_fire_lower',   (select countif(ev_fire_lower) from ev_vs_petrol_by_year)
    union all select 'ncap_complaints',       (select sum(complaints) from ncap)
    union all select 'pct_rated_4_or_5_stars', (
        select 100 * safe_divide(countif(overall_stars >= 4), count(*)) from {{ ref('gold_ncap_vs_complaints') }})
    union all select 'four_star_crash_pct',   (select crash_pct from ncap_by_stars where overall_stars = 4)
    union all select 'five_star_crash_pct',   (select crash_pct from ncap_by_stars where overall_stars = 5)
    union all select 'four_star_injury_pct',  (select injury_pct from ncap_by_stars where overall_stars = 4)
    union all select 'five_star_injury_pct',  (select injury_pct from ncap_by_stars where overall_stars = 5)
    union all select 'four_star_fire_pct',    (select fire_pct from ncap_by_stars where overall_stars = 4)
    union all select 'five_star_fire_pct',    (select fire_pct from ncap_by_stars where overall_stars = 5)
    union all select 'four_star_death_pct',   (select death_pct from ncap_by_stars where overall_stars = 4)
    union all select 'five_star_death_pct',   (select death_pct from ncap_by_stars where overall_stars = 5)
    union all select 'ncap_car_crash_pct',    (
        select 100 * safe_divide(sum(crashes), sum(complaints)) from ncap where body_type = 'PASSENGER CAR')
    union all select 'ncap_truck_crash_pct',  (
        select 100 * safe_divide(sum(crashes), sum(complaints)) from ncap where body_type = 'TRUCK')
    -- biggest crash-share gap between the low and high rollover halves of any one body type
    union all select 'ncap_max_rollover_gap', (
        select max(abs(l.crash_pct - h.crash_pct))
        from ncap_by_body_half l join ncap_by_body_half h using (body_type)
        where l.lower_half and not h.lower_half)
    union all select 'fars_deaths',           (select sum(deaths) from {{ ref('gold_fars_state_year') }})
    union all select 'fars_first_year',       (select min(crash_year) from {{ ref('gold_fars_state_year') }})
    union all select 'fars_last_year',        (select max(crash_year) from {{ ref('gold_fars_state_year') }})
    union all select 'fars_us_rate',          (
        select sum(deaths) / sum(population) * 100000 from {{ ref('gold_fars_state_year') }})
    union all select 'fars_top_rate',         (select max(rate) from fars_states)
    union all select 'fars_low_rate',         (select min(rate) from fars_states)
    union all select 'fars_hotspots',         (select hotspots from fars_hot)
    union all select 'pct_hotspot_pedestrian', (select ped_pct from fars_hot)
    union all select 'pct_urban_pedestrian',  (select ped_pct from fars_urban)
    union all select 'pct_hotspot_dark',      (select dark_pct from fars_hot)
    union all select 'pct_urban_dark',        (select dark_pct from fars_urban)
    union all select 'collision_crashes',     (select sum(vehicles) / 2 from {{ ref('gold_fars_collision_matrix') }})
    union all select 'collision_deaths',      (select sum(deaths) from {{ ref('gold_fars_collision_matrix') }})
    union all select 'pct_truck_car',         (select car_pct from collisions where vehicle_type = 'Large truck')
    union all select 'pct_pickup_car',        (select car_pct from collisions where vehicle_type = 'Pickup')
    union all select 'pct_suv_car',           (select car_pct from collisions where vehicle_type = 'SUV')
    union all select 'pct_pickup_car_drivers', (select car_driver_pct from collisions where vehicle_type = 'Pickup')
    union all select 'pct_motorcycle_side',   (select 100 - car_pct from collisions where vehicle_type = 'Motorcycle')
)
select
    stat_key,
    value,
    case
        when stat_key = 'vehicle_recalls'                       then format('%dk', cast(round(value / 1000) as int64))
        when stat_key in ('ev_weight_gap_min', 'ev_weight_gap_max')
                                                                then format("%'d", cast(round(value, -2) as int64))
        when stat_key = 'strong_spikes_p_value'                 then format('%.2f', value)
        when stat_key = 'ncap_max_rollover_gap'                 then format('%.1f', value)
        when stat_key in ('first_model_year', 'last_model_year', 'fars_first_year', 'fars_last_year')
                                                                then format('%d', cast(value as int64))
        when stat_key like 'fars_%rate'                         then format('%.1f', value)
        when stat_key like '%death_pct'                         then format('%.2f%%', value)
        when stat_key like '%crash_pct' or stat_key like '%fire_pct' or stat_key like '%injury_pct'
                                                                then format('%.1f%%', value)
        when stat_key like 'pct_%' or stat_key = 'max_r2_pct'   then format('%d%%', cast(round(value) as int64))
        else format("%'d", cast(round(value) as int64))
    end as display
from stats
