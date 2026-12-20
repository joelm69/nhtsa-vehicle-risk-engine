-- One row per model and model_years, scores inside 0-10, two lists of equal size in every vehicle type, and no part named in more than all of a model's complaints.
-- The model-family rule must give one family key per spelling. Returns any row that breaks a rule.
with s as (select * from {{ ref('gold_vehicle_problem_score') }})
select 'duplicate model' as problem, concat(make, ' ', model, ' ', model_years) as detail from s group by 2 having count(*) > 1
union all
select 'score outside 0-10', concat(make, ' ', model) from s where problem_score not between 0 and 10
union all
select 'lists differ in size', concat(vehicle_type, ' ', model_years) from s group by vehicle_type, model_years
having countif(list_name = 'Fewest reported problems') != countif(list_name = 'Most reported problems') or (count(*) >= 3 and countif(list_name = 'Most reported problems') = 0)
union all
-- a model's years must add up to its all-years complaints, unless a thin year was left out
select 'years exceed total', concat(make, ' ', model) from s group by make, model
having sum(if(model_years like 'All%', 0, complaints)) > sum(if(model_years like 'All%', complaints, 0))
union all
select 'part above 100%', concat(make, ' ', model, ' ', part_group) from {{ ref('gold_vehicle_problem_parts') }} where complaint_pct > 100
union all
select 'family rule', concat(mk, ' ', md) from unnest([
    struct('FORD' as mk, 'F250SD' as md, 'F250' as want), ('FORD', 'F150LIGHTNINGBEV', 'F150LIGHTNINGBEV'), ('FORD', 'F150HYBRID', 'F150'),
    ('CHEVROLET', 'SILVERADO', 'SILVERADO1500'), ('CHEVROLET', 'SILVERADO2500', 'SILVERADOHD'), ('GMC', 'SIERRALIMITED', 'SIERRA1500'),
    ('MERCEDESBENZ', 'C300', 'CCLASS'), ('MERCEDESBENZ', 'GLECLASS', 'GLECLASS'), ('LEXUS', 'RX350L', 'RX'), ('BMW', '330I', '3SERIES'),
    ('RAM', 'PROMASTERCITY', 'PROMASTERCITY'), ('TOYOTA', 'CAMRY', 'CAMRY')])
where {{ model_family('mk', 'md') }} != want
