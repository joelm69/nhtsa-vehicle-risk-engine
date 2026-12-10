{{ config(materialized='table') }}
-- The VIN sample: up to N partial VINs per make-model-year inside the rolling window.
-- farm_fingerprint(vin) is a stable pseudo-random order (same idea as random.seed(42)):
-- a VIN's fingerprint never changes, so the sample stays put as new complaints arrive.
with vins as (
    select
        complaint_make,
        complaint_model,
        model_year,
        vin,
        count(*) as complaints               -- complaint records naming this VIN
    from {{ ref('stg_complaints') }}
    where vin is not null
      and length(vin) = 11
      and model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                         and {{ var('latest_model_year') }}
    group by 1, 2, 3, 4
),
sampled as (
    select *
    from vins
    qualify row_number() over (
        partition by complaint_make, complaint_model, model_year
        order by farm_fingerprint(vin)
    ) <= {{ var('vins_per_model_year') }}
)
-- a mistyped VIN can appear under two make-model-years: keep one, so the grain stays one row per VIN
select *
from sampled
qualify row_number() over (partition by vin order by complaints desc, complaint_make, complaint_model) = 1
