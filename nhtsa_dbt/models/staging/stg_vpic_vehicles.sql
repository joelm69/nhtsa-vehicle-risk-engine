-- One row = one partial VIN (configuration). Cleaned, typed, renamed.
-- Raw is loaded with every column as STRING (explicit schema), so all typing happens here.
select
    upper(trim(VIN))                              as vin,                    -- fix the case bug
    nullif(Make, '')                              as make,
    nullif(Model, '')                             as model,
    cast(nullif(ModelYear, '') as int64)          as model_year,             -- '' → NULL, then number
    nullif(BodyClass, '')                         as body_class,             -- needed for weight-by-body-style
    case                                                                     -- short, stable label for dashboards
        when BodyClass like 'Sport Utility Vehicle%'  then 'SUV'
        when BodyClass = 'Sedan/Saloon'               then 'Sedan'
        when nullif(BodyClass, '') is null            then null
        else 'Other'                                                         -- new body type: staging test warns
    end                                           as body_type,
    nullif(ElectrificationLevel, '')              as electrification_level,  -- '' → NULL
    nullif(FuelTypePrimary, '')                   as fuel_type_primary,
    cast(nullif(CurbWeightLB, '') as int64)       as curb_weight_lb,         -- '' → NULL, then number
    nullif(PlantCountry, '')                      as plant_country,
    nullif(PlantCity, '')                         as plant_city,
    ErrorCode                                     as error_code              -- already STRING: keeps "4,6,14" intact
from {{ source('nhtsa_raw', 'raw_vpic_decoded') }}
