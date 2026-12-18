-- Gold must keep every FARS death: the population join must not drop a state or year.
select g.deaths, s.deaths
from (select sum(deaths) as deaths from {{ ref('gold_fars_state_year') }}) as g
cross join (select sum(deaths) as deaths from {{ ref('stg_fars_accident') }}) as s
where g.deaths != s.deaths
