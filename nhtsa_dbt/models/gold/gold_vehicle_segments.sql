-- K-Means vehicle segments, trained in BigQuery ML on every build (weekly on Cloud Run).
-- Same setup as the Tableau prototype: 4 features, normalised, K = 4, scoped to cars, MPVs and
-- trucks with all 4 specs filled (motorcycles have no curb weight in vPIC; doors were dropped
-- because they removed most trucks: complete-case bias).
{%- set features = "curb_weight_lb, displacement_l, engine_cylinders, gvwr_max_lb" %}
{%- set in_scope %}
    vehicle_type in ('Passenger car', 'MPV', 'Truck')
    and curb_weight_lb is not null and displacement_l is not null
    and engine_cylinders is not null and gvwr_max_lb is not null
{%- endset %}
{#- not this.schema: at parse time it still points at the default (staging) dataset #}
{%- set model_name = target.project ~ ".nhtsa_gold.vehicle_segment_kmeans" %}

{#- Deterministic training: kmeans++ picks random starting centres, so border vehicles switched
    clusters between retrains (Compact moved by ~440). CUSTOM init starts from 4 fixed seed
    vehicles, one per expected profile, each the same VIN every week (lowest farm_fingerprint).
    The seeds only set the STARTING point: K-Means still moves the centres to fit the data. #}
{%- set training_sql %}
    with base as (
        select vin, {{ features }}
        from __SPECS__
        where {{ in_scope }}
    ),
    seeds as (
        -- (no QUALIFY here: BigQuery ML's CREATE MODEL doesn't support it)
        select vin
        from (
            select vin, profile,
                row_number() over (partition by profile order by farm_fingerprint(vin)) as pick
            from (
            select vin,
                case
                    when engine_cylinders = 0                              then 'electric'
                    when gvwr_max_lb >= 10000                              then 'heavy_duty'
                    when engine_cylinders = 4 and gvwr_max_lb <= 7000      then 'compact'
                    when engine_cylinders in (6, 8) and gvwr_max_lb <= 8000 then 'v6_v8'
                end as profile
            from base
            )
            where profile is not null
        )
        where pick = 1
    )
    select {{ features }}, vin in (select vin from seeds) as is_seed
    from base
{%- endset %}

{#- the ref() inside the hook stays as text so dbt renders it at RUN time; rendered at parse
    time inside config() it points at this model's own (wrong) relation #}
{{ config(
    materialized='table',
    pre_hook="
      create or replace model `" ~ model_name ~ "`
      options (model_type = 'kmeans', num_clusters = 4, standardize_features = true,
               kmeans_init_method = 'custom', kmeans_init_col = 'is_seed', max_iterations = 50) as
      " ~ training_sql | replace('__SPECS__', "{{ ref('gold_vehicle_specs') }}")
) }}

with predicted as (
    select vin, centroid_id, curb_weight_lb, displacement_l, engine_cylinders, gvwr_max_lb
    from ML.PREDICT(
        model `{{ model_name }}`,
        (select vin, {{ features }} from {{ ref('gold_vehicle_specs') }} where {{ in_scope }})
    )
),

-- K-Means numbers its clusters arbitrarily, and retraining (or another tool) can change them.
-- Name each cluster by WHAT IS INSIDE it (its profile), never by its number or rank.
profiles as (
    select
        centroid_id,
        avg(engine_cylinders) as avg_cylinders,
        avg(gvwr_max_lb)      as avg_gvwr,
        avg(displacement_l)   as avg_displacement
    from predicted
    group by centroid_id
),

named as (
    select
        centroid_id,
        case
            when avg_cylinders < 1    then 'Electric'             -- structural zeros: no engine
            when avg_gvwr > 10000     then 'Heavy-duty pickups'   -- GVWR roughly double the rest
            -- the remaining clusters: split by engine size
            when avg_displacement = min(if(avg_cylinders >= 1 and avg_gvwr <= 10000, avg_displacement, null)) over ()
                                      then 'Compact (4-cylinder)'
            else 'V6 & V8'
        end as vehicle_segment
    from profiles
)

select p.vin, n.centroid_id, n.vehicle_segment
from predicted p
join named n using (centroid_id)
