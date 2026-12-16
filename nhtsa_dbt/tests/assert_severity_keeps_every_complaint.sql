-- gold_severity_by_powertrain must hold every complaint exactly once: a join that double counts
-- (or drops rows) changes the total.
select 'complaint total differs' as problem
from (select 1)
where (select sum(complaints) from {{ ref('gold_severity_by_powertrain') }})
   != (select sum(complaints) from {{ ref('gold_complaints_monthly') }})
