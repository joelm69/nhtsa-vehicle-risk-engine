select state_code, crash_year, count(*) as n
from {{ ref('gold_fars_state_year') }}
group by 1, 2
having count(*) > 1
