-- The three FARS files must agree: people killed per crash (person) = the crash's deaths (accident),
-- and occupants killed per vehicle (person) = the vehicle's deaths (vehicle). Returns any mismatch.
select 'crash' as level, coalesce(a.crash_id, p.crash_id) as id, a.deaths as reported, p.killed as counted
from {{ ref('stg_fars_accident') }} as a
full join (
    select crash_id, countif(is_killed) as killed from {{ ref('stg_fars_person') }} group by crash_id
) as p using (crash_id)
where a.deaths is distinct from p.killed

union all

select 'vehicle', coalesce(v.vehicle_id, p.vehicle_id), v.occupant_deaths, p.killed
from {{ ref('stg_fars_vehicle') }} as v
full join (
    select vehicle_id, countif(is_killed) as killed
    from {{ ref('stg_fars_person') }}
    where person_group = 'Vehicle occupant'
    group by vehicle_id
) as p using (vehicle_id)
where coalesce(v.occupant_deaths, 0) != coalesce(p.killed, 0)
