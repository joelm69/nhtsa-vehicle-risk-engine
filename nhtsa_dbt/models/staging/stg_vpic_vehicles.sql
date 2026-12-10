-- One row = one partial VIN (configuration). Cleaned, typed, renamed.
-- Raw is loaded with every column as STRING (explicit schema), so all typing happens here.
-- Raw now accumulates decodes across runs, so we keep one row per VIN (the latest load).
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
    nullif(PlantCountry, '')                      as plant_country,
    nullif(PlantState, '')                        as plant_state,
    nullif(PlantCity, '')                         as plant_city,
    ErrorCode                                     as error_code          -- STRING keeps "4,6,14" intact
from {{ source('nhtsa_raw', 'raw_vpic_decoded') }}
qualify row_number() over (partition by upper(trim(VIN)) order by VIN) = 1
