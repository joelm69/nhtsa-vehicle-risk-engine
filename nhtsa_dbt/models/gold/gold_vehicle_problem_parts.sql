-- What breaks on each scored model? One row = one model, model_years value ('All years' or
-- 'Model year 2017') and part group; complaints without a crash.
with complaints as (
    select
        make_key, {{ model_family('make_key', 'model_key') }} as family, model_year, odi_number, part_group
    from (
        select regexp_replace(c.complaint_make, r'[^A-Z0-9]', '') as make_key, regexp_replace(c.complaint_model, r'[^A-Z0-9]', '') as model_key,
               c.model_year, c.odi_number, coalesce(g.part_group, 'Other or not stated') as part_group,
               logical_or(coalesce(c.crash, false)) over (partition by c.odi_number, c.complaint_make, c.complaint_model, c.model_year) as crash
        from {{ ref('stg_complaints') }} c
        left join {{ ref('part_groups') }} g on g.system = trim(split(c.component, ':')[offset(0)])
        where c.model_year between {{ var('latest_model_year') - var('window_years') + 1 }}
                           and (select max(crash_year) - 2 from {{ ref('stg_fars_vehicle') }})  -- same years as the score
    )
    where not crash
),
models as (
    select make, model, vehicle_type, list_name, complaints, model_years,
           regexp_replace(make, r'[^A-Z0-9]', '') as make_key, regexp_replace(model, r'[^A-Z0-9]', '') as model_key
    from {{ ref('gold_vehicle_problem_score') }}
)
select
    m.make, m.model, m.vehicle_type, m.list_name, c.part_group,
    m.model_years,
    count(distinct c.odi_number)                                    as part_complaints,
    round(100 * count(distinct c.odi_number) / any_value(m.complaints), 1) as complaint_pct
from (select *, {{ model_family('make_key', 'model_key') }} as family from models) m
join complaints c on c.make_key = m.make_key and c.family = m.family
    and (m.model_years like 'All%' or m.model_years = concat('Model year ', c.model_year))
group by 1, 2, 3, 4, 5, 6
