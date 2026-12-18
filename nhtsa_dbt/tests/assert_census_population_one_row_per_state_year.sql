select state_code, year, count(*) as n
from {{ ref('census_state_population') }}
group by 1, 2
having count(*) > 1
