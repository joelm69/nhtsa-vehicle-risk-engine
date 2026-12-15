-- EV vs ICE: what share of complaints involve a fire, by powertrain?
-- A share of complaints, not fires per car on the road (no sales or registration counts).

-- Query 1: fire share by powertrain
with powertrain as (
    -- one powertrain per make, model and model year; drop mixed ones (e.g. Corolla 2022 ICE + Hybrid)
    -- so no complaint is counted in two groups
    select
        upper(make)                   as make,
        upper(model)                  as model,
        model_year,
        any_value(powertrain_group)   as powertrain   -- not named powertrain_group: HAVING would read the alias
    from nhtsa_gold.gold_vehicle_specs
    group by 1, 2, 3
    having count(distinct powertrain_group) = 1
)
select
    p.powertrain,                                      -- NULL = no single-powertrain match in the specs
    sum(c.complaints)                                  as complaints,
    sum(c.fires)                                       as fires,
    round(100 * sum(c.fires) / sum(c.complaints), 2)   as fire_pct
from nhtsa_gold.gold_complaints_monthly c
left join powertrain p
       on c.make = p.make
      and c.model = p.model
      and c.model_year = p.model_year
group by 1
order by complaints desc;

-- Query 2: two-proportion z-test, BEV vs ICE fire share
-- Result 2026-12-15: z = -4.84, p = 0.0000013, significant (but see confounders: BEVs are newer, mostly Tesla)
with powertrain as (
    select upper(make) as make, upper(model) as model, model_year,
           any_value(powertrain_group) as powertrain
    from nhtsa_gold.gold_vehicle_specs
    group by 1, 2, 3
    having count(distinct powertrain_group) = 1
),
counts as (
    select
        sum(if(p.powertrain = 'BEV', c.fires, 0))      as x1,   -- BEV fires
        sum(if(p.powertrain = 'BEV', c.complaints, 0)) as n1,
        sum(if(p.powertrain = 'ICE', c.fires, 0))      as x2,   -- ICE fires
        sum(if(p.powertrain = 'ICE', c.complaints, 0)) as n2
    from nhtsa_gold.gold_complaints_monthly c
    join powertrain p
      on c.make = p.make and c.model = p.model and c.model_year = p.model_year
),
z as (
    select *,
        (x1 / n1 - x2 / n2)
          / sqrt(((x1 + x2) / (n1 + n2)) * (1 - (x1 + x2) / (n1 + n2)) * (1 / n1 + 1 / n2)) as z_score
    from counts
)
select
    x1, n1, round(100 * x1 / n1, 2) as bev_fire_pct,
    x2, n2, round(100 * x2 / n2, 2) as ice_fire_pct,
    round(z_score, 2) as z_score,
    -- BigQuery has no normal-curve function: |z| > 1.96 means p < 0.05, |z| > 3.29 means p < 0.001
    abs(z_score) > 1.96 as significant_at_5pct
from z;

-- Query 3: same z-test, model years 2021-2026 only (both groups about the same age)
with powertrain as (
    select upper(make) as make, upper(model) as model, model_year,
           any_value(powertrain_group) as powertrain
    from nhtsa_gold.gold_vehicle_specs
    group by 1, 2, 3
    having count(distinct powertrain_group) = 1
),
counts as (
    select
        sum(if(p.powertrain = 'BEV', c.fires, 0))      as x1,   -- BEV fires
        sum(if(p.powertrain = 'BEV', c.complaints, 0)) as n1,
        sum(if(p.powertrain = 'ICE', c.fires, 0))      as x2,   -- ICE fires
        sum(if(p.powertrain = 'ICE', c.complaints, 0)) as n2
    from nhtsa_gold.gold_complaints_monthly c
    join powertrain p
      on c.make = p.make and c.model = p.model and c.model_year = p.model_year
    where c.model_year >= 2021
),
z as (
    select *,
        (x1 / n1 - x2 / n2)
          / sqrt(((x1 + x2) / (n1 + n2)) * (1 - (x1 + x2) / (n1 + n2)) * (1 / n1 + 1 / n2)) as z_score
    from counts
)
select
    x1, n1, round(100 * x1 / n1, 2) as bev_fire_pct,
    x2, n2, round(100 * x2 / n2, 2) as ice_fire_pct,
    round(z_score, 2) as z_score,
    -- BigQuery has no normal-curve function: |z| > 1.96 means p < 0.05, |z| > 3.29 means p < 0.001
    abs(z_score) > 1.96 as significant_at_5pct
from z;

-- Query 4: is it EV vs ICE, or Tesla vs everyone? Fire share by make and powertrain, 2021-2026,
-- only makes that sell both a BEV and an ICE car (within-make comparison)
with powertrain as (
    select upper(make) as make, upper(model) as model, model_year,
           any_value(powertrain_group) as powertrain
    from nhtsa_gold.gold_vehicle_specs
    group by 1, 2, 3
    having count(distinct powertrain_group) = 1
),
by_make as (
    select
        c.make,
        p.powertrain,
        sum(c.complaints) as complaints,
        sum(c.fires)      as fires
    from nhtsa_gold.gold_complaints_monthly c
    join powertrain p
      on c.make = p.make and c.model = p.model and c.model_year = p.model_year
    where c.model_year >= 2021
      and p.powertrain in ('BEV', 'ICE')
    group by 1, 2
)
select
    make,
    sum(if(powertrain = 'BEV', complaints, 0))                                   as bev_complaints,
    round(100 * sum(if(powertrain = 'BEV', fires, 0))
              / nullif(sum(if(powertrain = 'BEV', complaints, 0)), 0), 2)        as bev_fire_pct,
    sum(if(powertrain = 'ICE', complaints, 0))                                   as ice_complaints,
    round(100 * sum(if(powertrain = 'ICE', fires, 0))
              / nullif(sum(if(powertrain = 'ICE', complaints, 0)), 0), 2)        as ice_fire_pct
from by_make
group by make
order by bev_complaints desc;
