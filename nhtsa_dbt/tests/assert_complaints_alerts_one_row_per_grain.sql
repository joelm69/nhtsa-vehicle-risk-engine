-- gold_complaints_alerts must have one row per make, model and month.
select make, model, received_month
from {{ ref('gold_complaints_alerts') }}
group by 1, 2, 3
having count(*) > 1
