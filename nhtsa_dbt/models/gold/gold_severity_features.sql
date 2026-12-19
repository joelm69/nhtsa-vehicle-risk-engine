-- Training table for the crash-severity rating. One row = one driver of a car, SUV, pickup or van in a fatal
-- two-vehicle crash. Target: did this driver die? At least one person died in every crash here, so the model says
-- who dies when a crash is fatal, never how likely a crash is.
-- No leakage: nothing that is only known after the crash (ejection, airbags, injuries, rollover) is a column here.
-- Single-vehicle crashes are left out: someone had to die, usually the driver, so they say little about the vehicle.

with ncap_weight as (
    -- one row per key BEFORE the join, so a vehicle can't be duplicated. Variants differ by a few lb: average them
    select make_key, model_key, model_year, avg(curb_weight_lb) as curb_weight_lb
    from {{ ref('stg_ncap') }}
    where curb_weight_lb > 0
    group by 1, 2, 3
)

select
    v.vehicle_id,
    v.crash_id,
    v.crash_year,
    p.is_killed                                       as driver_died,
    -- the vehicle: the only part a score may depend on
    v.make_key,
    v.model_key,
    v.model_year,
    v.vehicle_type,
    greatest(v.crash_year - v.model_year, 0)          as vehicle_age,      -- next year's models are sold early: -1 becomes 0
    w.curb_weight_lb,                                                      -- null = make and model unknown or never in NCAP
    -- the crash and the driver: held the same for every vehicle when scoring
    o.vehicle_type                                    as other_vehicle_type,
    p.age                                             as driver_age,
    p.sex                                             as driver_sex,
    v.speed_limit_mph,
    a.rural_urban = 'Rural'                           as is_rural,
    a.light_condition like 'Dark%'                    as is_dark,
    case
        when v.first_impact_point in ('11 Clock Point', '12 Clock Point', '1 Clock Point')  then 'Front'
        when v.first_impact_point in ('8 Clock Point', '9 Clock Point', '10 Clock Point')
          or v.first_impact_point like 'Left%'                                              then 'Left (driver side)'
        when v.first_impact_point in ('2 Clock Point', '3 Clock Point', '4 Clock Point')
          or v.first_impact_point like 'Right%'                                             then 'Right'
        when v.first_impact_point in ('5 Clock Point', '6 Clock Point', '7 Clock Point')    then 'Rear'
        else 'Other or unknown'
    end                                               as impact_side
from {{ ref('stg_fars_vehicle') }} as v
join {{ ref('stg_fars_person') }} as p
    on p.vehicle_id = v.vehicle_id and p.person_type_code = 1
join {{ ref('stg_fars_vehicle') }} as o
    on o.crash_id = v.crash_id and o.vehicle_id != v.vehicle_id
join {{ ref('stg_fars_accident') }} as a
    on a.crash_id = v.crash_id
left join ncap_weight as w
    on w.make_key = v.make_key and w.model_key = v.model_key and w.model_year = v.model_year
where v.vehicles_in_crash = 2
  and v.vehicle_type in ('Car', 'SUV', 'Pickup', 'Van')
