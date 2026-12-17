-- One row = one partial VIN (configuration). Cleaned, typed, renamed.
-- Raw is loaded with every column as STRING (explicit schema), so all typing happens here.
-- Raw accumulates decodes across runs, so keep one row per VIN: any copy, since a VIN's decode never changes.
select
    upper(trim(VIN))                              as vin,
    nullif(Make, '')                              as make,
    nullif(Model, '')                             as model,
    cast(nullif(ModelYear, '') as int64)          as model_year,
    nullif(VehicleType, '')                       as vehicle_type,       -- PASSENGER CAR, MPV, TRUCK, MOTORCYCLE...
    nullif(BodyClass, '')                         as body_class,
    case                                                                 -- short, stable label for dashboards
        when BodyClass like 'Sport Utility Vehicle%' or BodyClass like 'Crossover%' then 'SUV'
        when BodyClass = 'Sedan/Saloon'                                      then 'Sedan'
        when BodyClass = 'Pickup'                                            then 'Pickup'
        when BodyClass like 'Hatchback%'                                     then 'Hatchback'
        when BodyClass like '%Van%'                                          then 'Van'
        when BodyClass = 'Coupe' or BodyClass like 'Convertible%'            then 'Coupe/Convertible'
        when BodyClass like 'Wagon%'                                         then 'Wagon'
        when BodyClass like 'Motorcycle%'                                    then 'Motorcycle'
        when nullif(BodyClass, '') is null                                   then null
        else 'Other'                                                         -- staging test warns
    end                                           as body_type,
    nullif(ElectrificationLevel, '')              as electrification_level,
    nullif(FuelTypePrimary, '')                   as fuel_type_primary,
    cast(nullif(CurbWeightLB, '') as int64)       as curb_weight_lb,
    safe_cast(nullif(DisplacementL, '') as float64)   as displacement_l,
    safe_cast(nullif(EngineCylinders, '') as int64)   as engine_cylinders,
    safe_cast(nullif(Doors, '') as int64)             as doors,
    -- GVWR is text like "Class 1C: 4,001 - 5,000 lb (1,814 - 2,268 kg)": keep the upper limit in lb
    safe_cast(replace(regexp_extract(GVWR, r'([\d,]+) lb(?: or less| and above)? \('), ',', '') as int64)
                                                  as gvwr_max_lb,
    nullif(PlantCountry, '')                      as plant_country,
    nullif(PlantState, '')                        as plant_state,
    nullif(PlantCity, '')                         as plant_city,
    ErrorCode                                     as error_code          -- STRING keeps "4,6,14" intact
from {{ source('nhtsa_raw', 'raw_vpic_decoded') }}
qualify row_number() over (partition by upper(trim(VIN)) order by VIN) = 1
