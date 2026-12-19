-- The matrix must hold every occupant death in two-vehicle crashes once, count each crash's two vehicles,
-- have one row per pair and year, and agree with itself: deaths in A when hitting B = B's other_deaths. Returns any mismatch.
with m as (select * from {{ ref('gold_fars_collision_matrix') }}),
s as (
    select sum(occupant_deaths) as deaths, count(*) as vehicles
    from {{ ref('stg_fars_vehicle') }} where vehicles_in_crash = 2
)

select 'total' as problem, cast(null as string) as vehicle_type, cast(null as string) as other_vehicle_type
from (select sum(deaths) as deaths, sum(vehicles) as vehicles from m) as t cross join s
where t.deaths is distinct from s.deaths or t.vehicles is distinct from s.vehicles

union all
select 'duplicate row', vehicle_type, other_vehicle_type from m group by 2, 3, crash_year having count(*) > 1

union all
select 'sides disagree', a.vehicle_type, a.other_vehicle_type
from m as a
left join m as b on a.vehicle_type = b.other_vehicle_type and a.other_vehicle_type = b.vehicle_type and a.crash_year = b.crash_year
where a.deaths is distinct from b.other_deaths or a.driver_deaths is distinct from b.other_driver_deaths or a.crashes is distinct from b.crashes
