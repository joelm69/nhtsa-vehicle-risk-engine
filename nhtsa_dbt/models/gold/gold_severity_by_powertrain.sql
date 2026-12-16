-- One row = one powertrain, model year and make: complaints and how many mention a fire, a crash,
-- an injury or a death (complaints, not people). Same measures for every powertrain, so no group is singled out.
-- Work out shares as sum(x) / sum(complaints): a share of complaints, not a rate per car on the road.
with powertrain as (
    -- one powertrain per make, model and model year; mixed years (e.g. Corolla 2022 ICE + Hybrid)
    -- are left out so no complaint lands in two groups
    select
        regexp_replace(upper(make), r'[^A-Z0-9]', '')   as make_key,   -- MACH-E vs MACH E
        regexp_replace(upper(model), r'[^A-Z0-9]', '')  as model_key,
        model_year,
        any_value(powertrain_group)                     as powertrain
    from {{ ref('gold_vehicle_specs') }}
    group by 1, 2, 3
    having count(distinct powertrain_group) = 1
)
select
    coalesce(p.powertrain, 'Unmatched')  as powertrain,   -- shortcut: F-150 Lightning decodes as plain F-150 (mixed), so it stays Unmatched
    c.model_year,
    sum(c.complaints)                    as complaints,
    sum(c.fires)                         as fires,
    sum(c.crashes)                       as crashes,
    sum(c.complaints_with_injuries)      as complaints_with_injuries,
    sum(c.complaints_with_deaths)        as complaints_with_deaths,
    c.make                                              -- last: new columns go at the end for Tableau
from {{ ref('gold_complaints_monthly') }} c
left join powertrain p
       on regexp_replace(c.make, r'[^A-Z0-9]', '')  = p.make_key
      and regexp_replace(c.model, r'[^A-Z0-9]', '') = p.model_key
      and c.model_year = p.model_year
group by powertrain, c.model_year, c.make
