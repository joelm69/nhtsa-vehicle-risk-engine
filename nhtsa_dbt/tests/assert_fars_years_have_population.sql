-- Every state and crash year in FARS needs a population, or its deaths per 100k would be null.
-- Fails when NHTSA publishes a FARS year the census_state_population seed does not have yet.
select distinct f.crash_year, f.state_code, f.state_name
from {{ ref('stg_fars_accident') }} as f
left join {{ ref('census_state_population') }} as p
    on p.state_code = f.state_code and p.year = f.crash_year
where p.population is null
