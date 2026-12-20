-- One row = one moving motor vehicle in a fatal crash (FARS vehicle.csv). Parked vehicles are not in this file.
-- Only columns present in every year are used (the wildcard reads the schema of the newest table), except the
-- VIN-decoded make and model, which NHTSA added in 2020: null before that.
-- VIN, driver licence, ZIP, height and weight stay in raw.

with raw as (
    select _TABLE_SUFFIX as table_year, r.*
    from {{ source('nhtsa_raw', 'raw_fars_vehicle') }} as r
),

typed as (
    select
        safe_cast(table_year as int64) * 1000000 + safe_cast(ST_CASE as int64) as crash_id,
        safe_cast(table_year as int64)                  as crash_year,
        safe_cast(VEH_NO as int64)                      as vehicle_no,
        safe_cast(VE_FORMS as int64)                    as vehicles_in_crash,
        if(safe_cast(MOD_YEAR as int64) < 9998, safe_cast(MOD_YEAR as int64), null) as model_year,  -- 9998/9999 = unknown
        MAKENAME                                        as make_name,
        safe_cast(BODY_TYP as int64)                    as body_type_code,  -- group on the code: names are reworded between years
        BODY_TYPNAME                                    as body_type_name,
        safe_cast(DEATHS as int64)                      as occupant_deaths,
        if(safe_cast(TRAV_SP as int64) < 997, safe_cast(TRAV_SP as int64), null) as travel_speed_mph,  -- unknown for about 60% of vehicles
        if(safe_cast(VSPD_LIM as int64) between 1 and 97, safe_cast(VSPD_LIM as int64), null) as speed_limit_mph,
        case when SPEEDREL = '0' then false when SPEEDREL in ('2', '3', '4', '5') then true end as is_speeding_related,
        -- 8 = not applicable, used for motorcycles from 2022; before that they were coded 0
        case when ROLLOVER = '0' then false when ROLLOVER in ('1', '2', '3', '9') then true end as is_rollover,
        IMPACT1NAME                                     as first_impact_point,
        M_HARMNAME                                      as most_harmful_event,
        case HIT_RUN when '0' then false when '1' then true end   as is_hit_and_run,
        DR_DRINK = '1'                                  as is_driver_drinking,
        nullif(regexp_replace(upper(VPICMAKENAME), r'[^A-Z0-9]', ''), '')  as make_key,   -- same keys as stg_ncap
        nullif(regexp_replace(upper(VPICMODELNAME), r'[^A-Z0-9]', ''), '') as model_key,
        -- critical event 50-78 = another vehicle in, or coming into, this vehicle's lane: the other driver started it
        safe_cast(P_CRASH2 as int64) between 50 and 78  as other_driver_started
    from raw
)

select
    crash_id * 1000 + vehicle_no as vehicle_id,
    * except (make_key, model_key, other_driver_started),
    -- NHTSA's own groups, except codes whose name says the type is unknown (49, 79, 98, 99)
    case
        when body_type_code between 1 and 13 or body_type_code = 17 then 'Car'
        when body_type_code in (14, 15, 16, 19)                     then 'SUV'
        when body_type_code between 20 and 29                       then 'Van'
        when body_type_code between 30 and 39                       then 'Pickup'
        when body_type_code between 50 and 59                       then 'Bus'
        when body_type_code in (60, 61, 62, 63, 64, 66, 67, 71, 72, 78) then 'Large truck'  -- over 10,000 lbs, heavy pickups (67) included
        when body_type_code between 80 and 89                       then 'Motorcycle'  -- mopeds and scooters included
        when body_type_code in (49, 79, 98, 99) or body_type_code is null then 'Unknown'
        else 'Other'  -- motorhomes, ATVs, farm and construction equipment, golf carts
    end as vehicle_type,
    make_key,
    model_key,
    other_driver_started
from typed
