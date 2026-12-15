-- One row = one complaint record (CMPLID), vehicles only (PROD_TYPE 'V': not tyres, equipment
-- or child seats). Narratives, complainant city/state and dealer details stay in raw: they can
-- hold personal details and must never reach the public dashboard.
select
    cast(CMPLID as int64)                         as complaint_id,
    ODINO                                         as odi_number,
    upper(trim(MAKETXT))                          as complaint_make,
    upper(trim(MODELTXT))                         as complaint_model,
    safe_cast(YEARTXT as int64)                   as model_year,      -- 9999 = unknown year
    nullif(upper(trim(VIN)), '')                  as vin,             -- partial VIN: first 11 chars
    CRASH = 'Y'                                   as crash,
    FIRE = 'Y'                                    as fire,
    safe_cast(INJURED as int64)                   as injured,
    safe_cast(DEATHS as int64)                    as deaths,
    nullif(COMPDESC, '')                          as component,
    safe.parse_date('%Y%m%d', FAILDATE)           as fail_date,
    safe.parse_date('%Y%m%d', DATEA)              as date_received,
    -- Only this yes/no leaves raw, never the text. "Should be recalled" is an early signal, so
    -- it doesn't count; "my car is under recall" usually means a reaction to a recall.
    regexp_contains(upper(CDESCR), r'RECALL')
        and not regexp_contains(upper(CDESCR),
            r'(SHOULD|NEEDS? TO|MUST|NEED A|WHY IS(N.T| THERE NOT)) (BE )?(A )?RECALL|NO RECALL|NOT (BEEN |UNDER |PART OF )?(A |ANY )?RECALL')
                                                  as mentions_recall
from {{ source('nhtsa_raw', 'raw_complaints') }}
where PROD_TYPE = 'V'
