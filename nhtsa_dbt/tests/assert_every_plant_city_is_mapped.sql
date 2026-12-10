-- Singular test: any staging plant city missing from the plant_locations seed.
-- Returns rows = test fails. Severity warn: a new plant shouldn't stop the pipeline,
-- but it would silently vanish from the map, so we want to hear about it.
{{ config(severity='warn') }}

select s.plant_country, s.plant_state, s.plant_city, count(*) as vins
from {{ ref('stg_vpic_vehicles') }} s
join {{ ref('stg_vin_sample') }} using (vin)
left join {{ ref('plant_locations') }} p
    on  s.plant_country = p.raw_country
    and s.plant_city = p.raw_city
    and coalesce(s.plant_state, '') = coalesce(p.raw_state, '')
where s.plant_city is not null
  and p.raw_city is null
group by 1, 2, 3
