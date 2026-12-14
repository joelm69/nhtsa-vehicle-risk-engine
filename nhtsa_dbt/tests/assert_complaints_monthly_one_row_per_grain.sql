-- gold_complaints_monthly must have one row per make, model, model year and month.
select make, model, model_year, received_month
from {{ ref('gold_complaints_monthly') }}
group by 1, 2, 3, 4
having count(*) > 1
