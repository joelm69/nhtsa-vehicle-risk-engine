-- One row = one NCAP-rated vehicle variant: make, model, model year, body style and drivetrain.
-- One model year can have several variants with different stars, so gold must collapse them to
-- one row per make-model-year before joining complaints (or a complaint counts twice).
-- Blanks and 0 mean "not tested", not "zero stars" or "zero risk": they become null.
-- Equipment flags are cleaned by macros/ncap_feature.sql

with raw as (
    select *
    from {{ source('nhtsa_raw', 'raw_ncap') }} as r
    -- the file has one exact duplicate row: keep one copy so the row id below is unique
    qualify row_number() over (partition by to_json_string(r)) = 1
)
select
    farm_fingerprint(to_json_string(raw))                         as ncap_row_id,  -- no id in the file
    upper(trim(MAKE))                                             as ncap_make,
    upper(trim(MODEL))                                            as ncap_model,
    safe_cast(MODEL_YR as int64)                                  as model_year,
    -- join keys: letters and digits only, the same rule gold uses for complaints (MACH-E = MACH E)
    regexp_replace(upper(MAKE), r'[^A-Z0-9]', '')                 as make_key,
    regexp_replace(upper(MODEL), r'[^A-Z0-9]', '')                as model_key,
    nullif(trim(BODY_STYLE), '')                                  as body_style,
    nullif(trim(DRIVE_TRAIN), '')                                 as drive_train,
    nullif(trim(VEHICLE_CLASS), '')                               as vehicle_class,
    safe_cast(OVERALL_STARS as int64)                             as overall_stars,
    safe_cast(OVERALL_FRNT_STARS as int64)                        as frontal_stars,
    safe_cast(OVERALL_SIDE_STARS as int64)                        as side_stars,
    safe_cast(ROLLOVER_STARS as int64)                            as rollover_stars,
    -- chance of rolling over in a single-vehicle crash (0.169 = 16.9%); 0 = not tested
    nullif(safe_cast(ROLLOVER_POSSIBILITY as float64), 0)         as rollover_risk,
    nullif(safe_cast(CURB_WEIGHT as int64), 0)                    as curb_weight_lb,
    {{ ncap_feature('CRASH_IMMINENT_BRAKE') }}                    as auto_emergency_braking,
    {{ ncap_feature('LANE_DEPARTURE_WARNING') }}                  as lane_departure_warning,
    {{ ncap_feature('BLIND_SPOT_DETECTION') }}                    as blind_spot_detection,
    -- VEHICLE_CLASS is blank on most rows from 2017 on: fall back to the body style (PU/CC = pickup)
    coalesce(nullif(trim(VEHICLE_CLASS), ''), case
        when upper(BODY_STYLE) like '%PU/%'                               then 'TRUCK'
        when upper(BODY_STYLE) like '%SUV%'                               then 'SUV'
        when regexp_contains(upper(trim(BODY_STYLE)), r'^(VAN|PV|MV|WAGON)') then 'VAN'
        when nullif(trim(BODY_STYLE), '') is not null                     then 'PASSENGER CAR'
    end)                                                          as body_type
from raw
