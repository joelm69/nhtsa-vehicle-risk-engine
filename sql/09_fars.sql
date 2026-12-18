-- FARS fatal crashes by state: counts vs rates, and a reconcile against raw and NHTSA's own tables.
-- One row in gold_fars_state_year = one state in one crash year (2017-2024).

-- Query 1: New York vs Wyoming. Deaths alone, then deaths per 100k people
-- Multi-year rate = sum(deaths) / sum(population), not the average of the yearly rates
select
    state_name,
    sum(deaths)                                                as deaths,
    cast(avg(population) as int64)                             as avg_population,
    round(sum(deaths) / sum(population) * 100000, 1)           as deaths_per_100k,
    round(sum(population) / sum(deaths))                       as people_per_death
from `nhtsa-517016.nhtsa_gold.gold_fars_state_year`
where state_name in ('New York', 'Wyoming')
group by state_name
order by deaths_per_100k desc;

-- Query 2: Texas 2022 three ways. All three columns must agree
-- raw = straight from NHTSA's file, no dbt. gold = what Tableau will use
select
    (select sum(cast(FATALS as int64))
       from `nhtsa-517016.nhtsa_raw.raw_fars_accident_2022`
      where STATE = '48')                                      as raw_deaths,
    (select sum(deaths)
       from `nhtsa-517016.nhtsa_staging.stg_fars_accident`
      where state_code = 48 and crash_year = 2022)             as staging_deaths,
    (select deaths
       from `nhtsa-517016.nhtsa_gold.gold_fars_state_year`
      where state_code = 48 and crash_year = 2022)             as gold_deaths;

-- Then compare gold_deaths with NHTSA's published number for Texas 2022
-- Search: NHTSA FARS Encyclopedia, States, Texas, 2022 (or NHTSA Traffic Safety Facts state data)
