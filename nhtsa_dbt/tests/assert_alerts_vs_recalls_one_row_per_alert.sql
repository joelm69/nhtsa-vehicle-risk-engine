-- gold_alerts_vs_recalls must have one row per vehicle-month, and every alert must be in it.
select 'duplicate vehicle-month' as problem
from {{ ref('gold_alerts_vs_recalls') }}
group by make, model, received_month
having count(*) > 1
union all
select 'alerts missing'
from (select 1)
where (select countif(is_alert) from {{ ref('gold_alerts_vs_recalls') }})
   != (select countif(is_alert) from {{ ref('gold_complaints_alerts') }})
