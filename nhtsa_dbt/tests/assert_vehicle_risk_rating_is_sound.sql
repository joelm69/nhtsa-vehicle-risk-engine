-- One row per NCAP-rated model year, every rating inside 0-100, and a heavier version of the same vehicle type and
-- year must never get a higher severity rating (the model's main effect). Returns any row that breaks a rule.
with r as (select * from {{ ref('gold_vehicle_risk_rating') }})

select 'rows missing or duplicated' as problem, cast(null as string) as vehicle
from (select (select count(*) from r) as n, (select count(*) from (select distinct make, model, model_year from r)) as d,
             (select count(*) from {{ ref('gold_ncap_vs_complaints') }}) as expected)
where n != expected or d != expected
union all
select 'rating outside 0-100', concat(make, ' ', model, ' ', model_year) from r
where severity_rating not between 0 and 100 or defects_rating not between 0 and 100 or crash_test_rating not between 0 and 100
union all
select 'heavier but rated riskier', concat(a.make, ' ', a.model, ' ', a.model_year)
from r a join r b using (vehicle_type, model_year)
where a.curb_weight_lb > b.curb_weight_lb and a.severity_rating > b.severity_rating
