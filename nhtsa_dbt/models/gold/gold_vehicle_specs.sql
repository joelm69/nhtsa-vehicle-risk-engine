-- One row = one VIN configuration, within the rolling model-year window. Feeds Tableau.
select
    vin,
    make,
    model,
    model_year,
    coalesce(body_class, 'Unknown')                      as body_class,
    coalesce(body_type, 'Unknown')                       as body_type,   -- short label: Sedan / SUV / Other
    case
        when electrification_level like 'BEV%'          then 'BEV'
        when electrification_level like '%HEV%'         then 'Hybrid'   -- HEV, Strong HEV and PHEV
        when electrification_level is null
             and fuel_type_primary = 'Gasoline'         then 'ICE'      -- petrol, corroborated by fuel type
        when electrification_level is null
             and fuel_type_primary = 'Diesel'           then 'Diesel'   -- priced differently by insurers
        else 'Unknown'
    end                                                  as powertrain_group,
    curb_weight_lb,
    plant_country,
    plant_city,
    error_code
from {{ ref('stg_vpic_vehicles') }}
where model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                     and {{ var('latest_model_year') }}
  -- drop VINs with error code 1 (bad check digit); match "1" as a whole code, not "11" or "14"
  and not regexp_contains(coalesce(error_code, ''), r'(^|,)1(,|$)')
  and vin is not null
  -- keep only the makes we sampled; a mistyped complaint VIN can decode to another maker
  and make in ('HYUNDAI', 'FORD', 'TESLA', 'TOYOTA')
  -- ...and only the models we sampled: catches right-maker/wrong-model typos (e.g. an F-150 among Escapes)
  and model in ('Model 3', 'Camry', 'Mustang Mach-E', 'Escape', 'Ioniq 5', 'Tucson')