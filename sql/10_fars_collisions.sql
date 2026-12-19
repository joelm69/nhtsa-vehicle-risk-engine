-- FARS two-vehicle crashes: who dies when a pickup and a car collide. Gold vs raw, 2024.
-- One row in gold_fars_collision_matrix = vehicle type x other vehicle's type x crash year.

-- Query 1: the gold answer
select crashes, deaths as pickup_deaths, other_deaths as car_deaths
from `nhtsa-517016.nhtsa_gold.gold_fars_collision_matrix`
where vehicle_type = 'Pickup' and other_vehicle_type = 'Car' and crash_year = 2024;

-- Query 2: the same three numbers straight from NHTSA's file, no dbt
-- Raw has one row per vehicle. A self-join puts the two vehicles of a crash on one row: a = pickup, b = car
-- BODY_TYP 30-39 = pickup, 1-13 and 17 = car. VE_FORMS = vehicles in the crash. Every raw column is text
select
    count(*)                         as crashes,
    sum(cast(a.DEATHS as int64))     as pickup_deaths,
    sum(cast(b.DEATHS as int64))     as car_deaths
from `nhtsa-517016.nhtsa_raw.raw_fars_vehicle_2024` as a
join `nhtsa-517016.nhtsa_raw.raw_fars_vehicle_2024` as b
  on  a.ST_CASE = b.ST_CASE          -- 1. same crash
  and a.VEH_NO != b.VEH_NO           -- 2. but not the same vehicle
where a.VE_FORMS = '2'
  and cast(a.BODY_TYP as int64) between 30 and 39
  and (cast(b.BODY_TYP as int64) between 1 and 13 or b.BODY_TYP = '17');
