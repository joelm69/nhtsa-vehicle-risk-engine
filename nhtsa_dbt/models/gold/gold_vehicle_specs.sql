-- One row = one VIN configuration, within the rolling model-year window. Feeds Tableau.
select
    s.vin,
    s.make,
    s.model,
    s.model_year,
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
    -- vPIC writes "UNITED STATES (USA)", which Tableau can't place; others just need title case
    case s.plant_country
        when 'UNITED STATES (USA)' then 'United States'
        else initcap(s.plant_country)
    end                                                  as plant_country,
    p.plant_city,                                        -- cleaned: ULSAN = UL-SAN, CUAUTITAN -> Cuautitlán
    p.plant_state,
    p.latitude                                           as plant_latitude,
    p.longitude                                          as plant_longitude,
    s.error_code
from {{ ref('stg_vpic_vehicles') }} s
left join {{ ref('plant_locations') }} p                 -- seed: hand-curated plant reference data
    on s.plant_country = p.raw_country and s.plant_city = p.raw_city
where s.model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                     and {{ var('latest_model_year') }}
  -- drop VINs with error code 1 (bad check digit); match "1" as a whole code, not "11" or "14"
  and not regexp_contains(coalesce(error_code, ''), r'(^|,)1(,|$)')
  and s.vin is not null
  -- keep only the makes we sampled; a mistyped complaint VIN can decode to another maker
  and s.make in ('HYUNDAI', 'FORD', 'TESLA', 'TOYOTA')
  -- ...and only the models we sampled: catches right-maker/wrong-model typos (e.g. an F-150 among Escapes)
  and s.model in ('Model 3', 'Camry', 'Mustang Mach-E', 'Escape', 'Ioniq 5', 'Tucson')