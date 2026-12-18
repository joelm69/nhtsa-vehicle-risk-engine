-- One row = one hotspot: a cluster of fatal crashes (DBSCAN) where each crash in its core has
-- at least 12 fatal crashes within 500 m (itself included), over all FARS years together.
-- 500 m / 12 chosen by trial: 1 km chained whole cities into one cluster (2,072 crashes);
-- 500 m / 8 gave 1,053 mostly tiny clusters; 500 m / 15 left only 45. Clusters are found within each state, so one spanning a state line is split.
-- These are counts, not rates: busy roads and big cities have more crashes because they carry more traffic.
-- Crash-level rows never leave BigQuery; only this summary goes to the Sheet.

{% set radius_m = 500 %}
{% set min_crashes = 12 %}

with clustered as (
    select
        *,
        st_clusterdbscan(crash_point, {{ radius_m }}, {{ min_crashes }})
            over (partition by state_code) as cluster_no
    from {{ ref('stg_fars_accident') }}
    where crash_point is not null
)

select
    state_code * 10000 + cluster_no                                    as hotspot_id,
    any_value(state_name)                                              as state_name,
    regexp_replace(approx_top_count(county_name, 1)[offset(0)].value, r' \(\d+\)$', '') as county_name,  -- drop the code: 'ORLEANS (71)'
    approx_top_count(city_name, 1)[offset(0)].value                    as city_name,
    approx_top_count(road_type, 1)[offset(0)].value                    as main_road_type,
    count(*)                                                           as crashes,
    sum(deaths)                                                        as deaths,
    min(crash_year)                                                    as first_year,
    max(crash_year)                                                    as last_year,
    round(100 * countif(pedestrians > 0) / count(*), 1)                as pedestrian_crash_pct,
    round(100 * countif(light_condition like 'Dark%') / count(*), 1)   as dark_crash_pct,
    round(st_y(st_centroid_agg(crash_point)), 5)                       as latitude,
    round(st_x(st_centroid_agg(crash_point)), 5)                       as longitude,
    {{ radius_m }}                                                     as radius_m,
    {{ min_crashes }}                                                  as min_crashes
from clustered
where cluster_no is not null
group by state_code, cluster_no
