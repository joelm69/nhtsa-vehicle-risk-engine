-- Which models have the fewest and the most reported problems? One row = one model family and
-- model_years: 'All years' ({{ var('latest_model_year') - var('window_years') + 1 }} to the newest with enough FARS data), or one year ('Model year 2017'). Filter to one value, never add them up.
-- Score 0-10, 10 = most reported problems, from four percentile ranks; the weights are a judgement, not a fact.
-- Crash-test stars are left out: they measure protection in a crash, not reliability.
-- Places are within a vehicle type, so vans compete with vans. A list holds 10 models, or a third of a small type.
-- Nobody publishes how many of each model are on the road, so complaints are divided by an estimate: the number of that
-- model in fatal crashes another driver started, which is close to a random sample of traffic. Crashes never count
-- against a model, and complaints that report a crash are left out.
-- A single year has few such crashes, so its complaint rate is pulled towards the model's own all-years rate, as if
-- year_prior more vehicles at that rate had been seen; its harm share likewise. Recalls need no estimate.
{% set first_year = var('latest_model_year') - var('window_years') + 1 %}
{% set min_complaints, min_fleet_sample = 50, 30 %}
{% set min_year_sample, year_prior = 5, 20 %}
{% set weights = {'complaint': 0.40, 'recall': 0.25, 'harm': 0.25, 'urgent': 0.10} %}

with span as (
    -- a model year needs about two years on the road before FARS holds enough of its cars: a new FARS year adds a model year
    select max(crash_year) - 2 as last_year from {{ ref('stg_fars_vehicle') }}
),
complaints as (
    -- one row per complaint first: raw has one per faulty part
    select make_key, {{ model_family('make_key', 'model_key') }} as family, model_year, make, model, harm
    from (
        select
            regexp_replace(complaint_make, r'[^A-Z0-9]', '')  as make_key,
            regexp_replace(complaint_model, r'[^A-Z0-9]', '') as model_key,
            model_year, odi_number,
            any_value(complaint_make)  as make,
            any_value(complaint_model) as model,
            logical_or(coalesce(crash, false)) as crash,
            logical_or(coalesce(fire, false) or coalesce(injured, 0) > 0 or coalesce(deaths, 0) > 0) as harm
        from {{ ref('stg_complaints') }}
        where model_year between {{ first_year }} and (select last_year from span)
        group by 1, 2, 3, 4
    )
    where not crash
),
complaints_by_year as (
    select make_key, family, model_year, count(*) as complaints, countif(harm) as harm_complaints
    from complaints group by 1, 2, 3
),
names as (
    -- the spelling owners use most
    select make_key, family, array_agg(struct(make, model) order by n desc, model limit 1)[offset(0)] as name
    from (select make_key, family, make, model, count(*) as n from complaints group by 1, 2, 3, 4)
    group by 1, 2
),
fleet as (
    select make_key, {{ model_family('make_key', 'model_key') }} as family, model_year, vehicle_type, count(*) as vehicles
    from {{ ref('stg_fars_vehicle') }}
    where other_driver_started and make_key is not null
      and vehicle_type in ('Car', 'SUV', 'Van', 'Pickup')
      and model_year between {{ first_year }} and (select last_year from span)
    group by 1, 2, 3, 4
),
fleet_by_year as (select make_key, family, model_year, sum(vehicles) as fleet_sample from fleet group by 1, 2, 3),
types as (
    select make_key, family, array_agg(vehicle_type order by n desc, vehicle_type limit 1)[offset(0)] as vehicle_type
    from (select make_key, family, vehicle_type, sum(vehicles) as n from fleet group by 1, 2, 3) group by 1, 2
),
recall_rows as (
    select make_key, {{ model_family('make_key', 'model_key') }} as family, model_year, campaign_number, urgent,
           model_year between {{ first_year }} and (select last_year from span) as in_window
    from (
        select regexp_replace(recall_make, r'[^A-Z0-9]', '') as make_key, regexp_replace(recall_model, r'[^A-Z0-9]', '') as model_key,
               model_year, campaign_number, coalesce(do_not_drive, false) or coalesce(park_outside, false) as urgent
        from {{ ref('stg_recalls') }}
    )
),
recalls_by_year as (
    select make_key, family, model_year, count(distinct campaign_number) as recalls,
           count(distinct if(urgent, campaign_number, null)) as urgent from recall_rows group by 1, 2, 3
),
recalls as (
    select make_key, family,
           count(distinct if(in_window, campaign_number, null)) as recall_campaigns,
           count(distinct if(urgent and in_window, campaign_number, null)) as urgent_recalls
    from recall_rows group by 1, 2   -- a family missing here has an unknown name, not zero recalls
),
by_year as (
    -- older cars have had longer to collect complaints and recalls: compare each with the average for its own model year
    select make_key, family, model_year, fleet_sample,
           coalesce(c.complaints, 0) as complaints, coalesce(c.harm_complaints, 0) as harm_complaints, coalesce(r.recalls, 0) as recalls, coalesce(r.urgent, 0) as urgent,
           fleet_sample * sum(coalesce(c.complaints, 0)) over (partition by model_year) / sum(fleet_sample) over (partition by model_year) as expected_complaints,
           avg(coalesce(r.recalls, 0)) over (partition by model_year) as expected_recalls
    from fleet_by_year
    join recalls using (make_key, family)
    left join complaints_by_year c using (make_key, family, model_year)
    left join recalls_by_year r using (make_key, family, model_year)
),
measures as (
    select make_key, family,
           sum(b.complaints) as complaints, sum(b.harm_complaints) as harm_complaints, sum(b.fleet_sample) as fleet_sample,
           sum(b.complaints) / sum(b.expected_complaints) as complaint_rate_vs_average,
           sum(b.recalls) / count(*) as recalls_per_model_year,
           sum(b.recalls) / sum(b.expected_recalls) as recalls_vs_average
    from by_year as b group by 1, 2
    having sum(b.complaints) >= {{ min_complaints }} and sum(b.fleet_sample) >= {{ min_fleet_sample }}
),
periods as (
    select m.make_key, m.family, 'All years' as model_years,
           m.complaints, m.harm_complaints, m.fleet_sample, m.complaint_rate_vs_average, m.recalls_per_model_year, m.recalls_vs_average,
           r.recall_campaigns, r.urgent_recalls,
           -- few complaints say little: pull the share towards the average, as if 50 average complaints were added
           (m.harm_complaints + 50 * sum(m.harm_complaints) over () / sum(m.complaints) over ()) / (m.complaints + 50) as harm_share
    from measures m join recalls r using (make_key, family)
    union all
    select b.make_key, b.family, concat('Model year ', b.model_year),  -- text, or Sheets stores a number and Tableau blanks the mix
           b.complaints, b.harm_complaints, b.fleet_sample,
           (b.complaints + {{ year_prior }} * b.expected_complaints / b.fleet_sample * m.complaint_rate_vs_average)
               / (b.expected_complaints + {{ year_prior }} * b.expected_complaints / b.fleet_sample),
           b.recalls, b.recalls / b.expected_recalls,
           b.recalls, b.urgent,
           (b.harm_complaints + 50 * m.harm_complaints / m.complaints) / (b.complaints + 50)
    from by_year b join measures m using (make_key, family)
    where b.fleet_sample >= {{ min_year_sample }}
),
ranked as (
    select p.*, n.name.make, n.name.model, t.vehicle_type,
        percent_rank() over (partition by model_years order by complaint_rate_vs_average) as complaint_rank,
        percent_rank() over (partition by model_years order by recalls_vs_average)        as recall_rank,
        percent_rank() over (partition by model_years order by harm_share)                as harm_rank,
        percent_rank() over (partition by model_years order by urgent_recalls)            as urgent_rank
    from periods p
    join names n using (make_key, family)
    join types t using (make_key, family)
),
tested as (
    -- the chosen weights, then each factor doubled in turn: a place on a list should survive a change of weights
    select make_key, family, model_years, vehicle_type, doubled,
        ({% for f, w in weights.items() %}{{ w }} * if(doubled = '{{ f }}', 2, 1) * {{ f }}_rank{{ ' + ' if not loop.last }}{% endfor %})
        / ({% for f, w in weights.items() %}{{ w }} * if(doubled = '{{ f }}', 2, 1){{ ' + ' if not loop.last }}{% endfor %}) as score
    from ranked cross join unnest(['none'{% for f in weights %}, '{{ f }}'{% endfor %}]) as doubled
),
placed as (
    select *, row_number() over (partition by doubled, model_years, vehicle_type order by score, make_key, family)      as fewest_place,
              row_number() over (partition by doubled, model_years, vehicle_type order by score desc, make_key, family) as most_place,
              least(10, floor(count(*) over (partition by doubled, model_years, vehicle_type) / 3))                  as list_size
    from tested
),
places as (
    select make_key, family, model_years,
           max(if(doubled = 'none', score, null))         as score,
           max(if(doubled = 'none', fewest_place, null))  as fewest_place,
           max(if(doubled = 'none', most_place, null))    as most_place,
           countif(fewest_place <= list_size)             as times_fewest,
           countif(most_place <= list_size)               as times_most,
           any_value(list_size)                           as list_size
    from placed group by 1, 2, 3
)
select
    make,
    case -- merged families take the family's name, not one version's (E300 is an E-Class)
        when family like '%CLASS' then regexp_replace(family, 'CLASS$', '-CLASS')
        when family like '%SERIES' then regexp_replace(family, 'SERIES$', ' SERIES')
        when family = 'SPRINTER' then 'SPRINTER'
        else model
    end as model,
    if(vehicle_type = 'Car', 'Passenger car', vehicle_type) as vehicle_type,
    round(10 * score, 1)                          as problem_score,
    fewest_place, most_place,
    case when fewest_place <= list_size then 'Fewest reported problems' when most_place <= list_size then 'Most reported problems' else 'In between' end as list_name,
    case when fewest_place <= list_size then times_fewest when most_place <= list_size then times_most end as times_in_list,  -- out of 5 weightings
    round(complaint_rate_vs_average, 2)           as complaint_rate_vs_average,   -- 2 = twice the average for its model years
    complaints,
    recall_campaigns,
    round(recalls_per_model_year, 1)              as recalls_per_model_year,
    urgent_recalls,
    harm_complaints,
    round(100 * safe_divide(harm_complaints, complaints), 1)  as harm_pct,
    fleet_sample,
    round(10 * complaint_rank, 1)                 as complaint_score,
    round(10 * recall_rank, 1)                    as recall_score,
    round(10 * harm_rank, 1)                      as harm_score,
    round(10 * urgent_rank, 1)                    as urgent_score,
    model_years
from ranked join places using (make_key, family, model_years)
