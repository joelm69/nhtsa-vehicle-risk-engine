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

{#- the ref() in the hook stays as text here so dbt renders it at RUN time; rendered at parse
    time inside config() it points at this model's own (wrong) relation #}
{{ config(
    materialized='table',
    pre_hook="
      create or replace model `" ~ model_name ~ "`
      options (model_type = 'kmeans', num_clusters = 4, standardize_features = true,
               kmeans_init_method = 'kmeans++', max_iterations = 50) as
      select " ~ features ~ " from {{ ref('gold_vehicle_specs') }} where " ~ in_scope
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
