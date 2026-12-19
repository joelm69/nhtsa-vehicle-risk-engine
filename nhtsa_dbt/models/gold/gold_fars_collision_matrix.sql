-- Who dies when two vehicles collide. One row = vehicle type x other vehicle's type x crash year, fatal two-vehicle crashes only.
-- Each crash is seen from both sides, so it fills two rows (Pickup-Car and Car-Pickup) or counts twice in one (Car-Car).
-- Totals: SUM(deaths) is right; SUM(crashes) double counts mixed pairs, so use SUM(vehicles) / 2 instead.
-- Ratio = SUM(other_deaths) / SUM(deaths), never an average of yearly ratios. It says who died, not who caused the crash.
-- Driver deaths are kept too: every vehicle has at most one driver, so they are not affected by how many people were on board.

with vehicles as (
    select v.crash_id, v.vehicle_id, v.crash_year, v.vehicle_type, v.occupant_deaths, coalesce(d.driver_deaths, 0) as driver_deaths
    from {{ ref('stg_fars_vehicle') }} as v
    left join (
        select vehicle_id, countif(is_killed) as driver_deaths
        from {{ ref('stg_fars_person') }}
        where person_type_code = 1
        group by vehicle_id
    ) as d using (vehicle_id)
    where v.vehicles_in_crash = 2
)

select
    a.vehicle_type,
    b.vehicle_type               as other_vehicle_type,
    a.crash_year,
    count(distinct a.crash_id)   as crashes,
    count(*)                     as vehicles,
    sum(a.occupant_deaths)       as deaths,
    sum(b.occupant_deaths)       as other_deaths,
    sum(a.driver_deaths)         as driver_deaths,
    sum(b.driver_deaths)         as other_driver_deaths
from vehicles as a
join vehicles as b on a.crash_id = b.crash_id and a.vehicle_id != b.vehicle_id
group by 1, 2, 3
