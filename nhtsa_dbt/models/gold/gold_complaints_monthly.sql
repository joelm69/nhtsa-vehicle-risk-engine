-- One row = one make, model, model year and month received. Counts only: work out shares as
-- sum(fires) / sum(complaints), never as an average of monthly shares.
with complaints as (
    -- NHTSA writes one row per faulty part, so collapse to one row per complaint and vehicle
    select
        odi_number,
        complaint_make      as make,
        complaint_model     as model,
        model_year,
        min(date_received)  as date_received,
        logical_or(crash)   as crash,
        logical_or(fire)    as fire,
        max(injured)        as injured,   -- max, not sum: the same people repeat on every part row
        max(deaths)         as deaths,
        logical_or(mentions_recall) as mentions_recall
    from {{ ref('stg_complaints') }}
    where model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                         and {{ var('latest_model_year') }}
    group by 1, 2, 3, 4
)
select
    make,
    model,
    model_year,
    date_trunc(date_received, month)  as received_month,
    count(*)                          as complaints,
    countif(crash)                    as crashes,
    countif(fire)                     as fires,
    coalesce(sum(injured), 0)         as injured,
    coalesce(sum(deaths), 0)          as deaths,
    countif(not mentions_recall)      as complaints_without_recall_mention,
    -- complaints that mention an injury or death, not people: one row reported 99 deaths, so
    -- counting people lets a single data-entry error dominate a group
    countif(injured > 0)              as complaints_with_injuries,
    countif(deaths > 0)               as complaints_with_deaths
from complaints
group by 1, 2, 3, 4
