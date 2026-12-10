-- One row = one sampled VIN configuration (all makes and models), within the rolling
-- model-year window. Feeds Tableau.
select
    v.vin,
    v.make,
    v.model,
    v.model_year,
    case v.vehicle_type                                  -- short labels for dashboards
        when 'PASSENGER CAR'                        then 'Passenger car'
        when 'MULTIPURPOSE PASSENGER VEHICLE (MPV)' then 'MPV'
        when 'TRUCK'                                then 'Truck'
        when 'MOTORCYCLE'                           then 'Motorcycle'
    end                                                  as vehicle_type,
    coalesce(v.body_class, 'Unknown')                    as body_class,
    coalesce(v.body_type, 'Unknown')                     as body_type,
    case
        when v.electrification_level like 'BEV%'          then 'BEV'
        when v.electrification_level like '%HEV%'         then 'Hybrid'   -- HEV, Strong HEV and PHEV
        when v.electrification_level is null
             and v.fuel_type_primary = 'Gasoline'         then 'ICE'      -- petrol, corroborated by fuel type
        when v.electrification_level is null
             and v.fuel_type_primary = 'Diesel'           then 'Diesel'   -- priced differently by insurers
        else 'Unknown'
    end                                                  as powertrain_group,
    v.curb_weight_lb,
    -- vPIC writes "UNITED STATES (USA)", "UNITED KINGDOM (UK)"...: Tableau and geocoders can't place
    -- those, so drop any "(...)" suffix, then title case. USA keeps its short familiar name.
    case v.plant_country
        when 'UNITED STATES (USA)' then 'United States'
        else initcap(regexp_replace(v.plant_country, r'\s*\(.*\)$', ''))
    end                                                  as plant_country,
    coalesce(p.plant_city, initcap(v.plant_city))        as plant_city,   -- seed fixes known spellings
    coalesce(p.plant_state, initcap(v.plant_state))      as plant_state,
    p.latitude                                           as plant_latitude,
    p.longitude                                          as plant_longitude,
    s.complaints                                         as complaint_records,
    v.error_code,
    -- NEW COLUMNS GO AT THE END: Tableau's Sheet connection breaks if existing columns shift position.
    -- clustering specs. An electric motor has no displacement or cylinders: for BEVs a blank is a
    -- structural zero, not missing data. For combustion engines a blank stays blank (truly unknown).
    case when v.electrification_level like 'BEV%' then coalesce(v.displacement_l, 0) else v.displacement_l end
                                                         as displacement_l,
    case when v.electrification_level like 'BEV%' then coalesce(v.engine_cylinders, 0) else v.engine_cylinders end
                                                         as engine_cylinders,
    v.doors,
    v.gvwr_max_lb
from {{ ref('stg_vin_sample') }} s
join {{ ref('stg_vpic_vehicles') }} v using (vin)
left join {{ ref('plant_locations') }} p                 -- seed: plant reference data (hand + geocoded)
    on  v.plant_country = p.raw_country
    and v.plant_city = p.raw_city
    and coalesce(v.plant_state, '') = coalesce(p.raw_state, '')   -- state too: many plants share a city name
where v.model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                       and {{ var('latest_model_year') }}
  -- drop VINs with error code 1 (bad check digit); match "1" as a whole code, not "11" or "14"
  and not regexp_contains(coalesce(v.error_code, ''), r'(^|,)1(,|$)')
  -- insurable road vehicles only. Trailers have no engine (a different insurance product) and
  -- "incomplete vehicles" are motorhome chassis: their VIN decodes to Ford/Freightliner, not Winnebago
  and v.vehicle_type in ('PASSENGER CAR', 'MULTIPURPOSE PASSENGER VEHICLE (MPV)', 'TRUCK', 'MOTORCYCLE')
  -- a mistyped complaint VIN can decode to another maker: keep it only if the decoded make
  -- matches the make the owner named. Letters/digits only (MERCEDES BENZ = MERCEDES-BENZ), and a
  -- prefix match either way, because names vary in length (INDIAN vs INDIAN MOTORCYCLE)
  and (
       starts_with(regexp_replace(s.complaint_make, r'[^A-Z0-9]', ''), regexp_replace(upper(v.make), r'[^A-Z0-9]', ''))
    or starts_with(regexp_replace(upper(v.make), r'[^A-Z0-9]', ''), regexp_replace(s.complaint_make, r'[^A-Z0-9]', ''))
  )
  and v.make is not null
