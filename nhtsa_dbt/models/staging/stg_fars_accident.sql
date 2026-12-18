-- One row = one fatal crash on a US public road (FARS, police-reported), crash years 2017 on (same start as the complaints window).
-- Raw has one table per year because columns move between years: the wildcard below matches
-- columns by name and takes the year from the table name. Only columns in the newest year are visible.
-- 77.7777 / 88.8888 / 99.9999 (and 777.7777 / 888.8888 / 999.9999) are codes for a missing location,
-- not places: they become null. The crash and its deaths still count in state totals.

with raw as (
    select _TABLE_SUFFIX as table_year, r.*
    from {{ source('nhtsa_raw', 'raw_fars_accident') }} as r
),

typed as (
    select
        safe_cast(table_year as int64)        as crash_year,
        safe_cast(ST_CASE as int64)           as st_case,
        safe_cast(STATE as int64)             as state_code,
        STATENAME                             as state_name,
        safe_cast(COUNTY as int64)            as county_code,
        COUNTYNAME                            as county_name,
        CITYNAME                              as city_name,
        safe_cast(MONTH as int64)             as crash_month,
        nullif(safe_cast(HOUR as int64), 99)  as crash_hour,   -- 99 = unknown
        DAY_WEEKNAME                          as day_of_week,
        RUR_URBNAME                           as rural_urban,
        FUNC_SYSNAME                          as road_type,
        ROUTENAME                             as route_type,
        HARM_EVNAME                           as first_harmful_event,
        MAN_COLLNAME                          as collision_type,
        LGT_CONDNAME                          as light_condition,
        WEATHERNAME                           as weather,
        safe_cast(VE_TOTAL as int64)          as vehicles,
        safe_cast(PERSONS as int64)           as persons_in_vehicles,
        safe_cast(PEDS as int64)              as pedestrians,
        safe_cast(FATALS as int64)            as deaths,
        safe_cast(LATITUDE as float64)        as lat_raw,
        safe_cast(LONGITUD as float64)        as lon_raw
    from raw
)

select
    crash_year * 1000000 + st_case                            as crash_id,  -- ST_CASE is unique only within a year
    * except (lat_raw, lon_raw),
    if(lat_raw < 77 and lon_raw < 0, lat_raw, null)           as latitude,
    if(lat_raw < 77 and lon_raw < 0, lon_raw, null)           as longitude,
    if(lat_raw < 77 and lon_raw < 0, st_geogpoint(lon_raw, lat_raw), null) as crash_point
from typed
