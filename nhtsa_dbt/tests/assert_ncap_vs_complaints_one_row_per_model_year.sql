-- gold_ncap_vs_complaints must have one row per make, model and model year (join keys):
-- a second row would count that model year's complaints twice.
select regexp_replace(upper(make), r'[^A-Z0-9]', '') as make_key,
       regexp_replace(upper(model), r'[^A-Z0-9]', '') as model_key,
       model_year
from {{ ref('gold_ncap_vs_complaints') }}
group by 1, 2, 3
having count(*) > 1
