-- One row = one person involved in a fatal crash (FARS person.csv): occupants, pedestrians, cyclists, injured or not.
-- Only columns present in every year are used: the wildcard reads the schema of the newest table.
-- Race, Hispanic origin, hospital, test results and exact time of death stay in raw.

with raw as (
    select _TABLE_SUFFIX as table_year, r.*
    from {{ source('nhtsa_raw', 'raw_fars_person') }} as r
),

typed as (
    select
        safe_cast(table_year as int64) * 1000000 + safe_cast(ST_CASE as int64) as crash_id,
        safe_cast(table_year as int64)          as crash_year,
        safe_cast(VEH_NO as int64)              as vehicle_no,  -- 0 = not in a vehicle
        safe_cast(PER_NO as int64)              as person_no,
        safe_cast(STR_VEH as int64)             as struck_by_vehicle_no,  -- people outside vehicles only
        safe_cast(PER_TYP as int64)             as person_type_code,
        PER_TYPNAME                             as person_type_name,
        if(safe_cast(AGE as int64) < 998, safe_cast(AGE as int64), null) as age,  -- 998/999 = unknown
        case SEX when '1' then 'Male' when '2' then 'Female' end as sex,
        INJ_SEVNAME                             as injury_severity,
        INJ_SEV = '4'                           as is_killed  -- 6 = died before the crash: not a crash death
    from raw
)

select
    (crash_id * 1000 + vehicle_no) * 1000 + person_no as person_id,
    -- joins to stg_fars_vehicle. Occupants of parked vehicles have an id with no match there.
    if(vehicle_no > 0, crash_id * 1000 + vehicle_no, null) as vehicle_id,
    if(struck_by_vehicle_no > 0, crash_id * 1000 + struck_by_vehicle_no, null) as struck_by_vehicle_id,
    * except (struck_by_vehicle_no),
    case
        when person_type_code in (1, 2, 9) then 'Vehicle occupant'
        when person_type_code = 3          then 'Parked vehicle occupant'
        when person_type_code = 5          then 'Pedestrian'
        when person_type_code in (6, 7)    then 'Cyclist'
        else 'Other non-occupant'  -- scooters, wheelchairs, horse-drawn, people in buildings
    end as person_group
from typed
