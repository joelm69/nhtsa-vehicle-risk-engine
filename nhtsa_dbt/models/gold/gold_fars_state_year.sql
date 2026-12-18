-- One row = one state (50 + DC) in one FARS crash year: fatal crashes, deaths, population, deaths per 100k.
-- Rates for several years together must be sum(deaths) / sum(population) * 100000,
-- not the average of the yearly rates (ratio of sums, not average of ratios).
-- Crashes with no usable location still count here; crashes_no_location shows how many.

with crashes as (
    select
        state_code,
        crash_year,
        count(*)                          as crashes,
        sum(deaths)                       as deaths,
        countif(crash_point is null)      as crashes_no_location
    from {{ ref('stg_fars_accident') }}
    group by 1, 2
)

select
    p.state_code,
    p.state_name,
    c.crash_year,
    c.crashes,
    c.deaths,
    p.population,
    round(c.deaths / p.population * 100000, 2) as deaths_per_100k,
    c.crashes_no_location
from crashes as c
join {{ ref('census_state_population') }} as p   -- tests/assert_fars_years_have_population.sql: no crash year is dropped here
    on p.state_code = c.state_code and p.year = c.crash_year
