-- One row = one recall record: a campaign, for one make, model, model year and component.
-- A campaign covering four model years has at least four rows. Vehicles only (RCLTYPECD 'V':
-- not tyres, equipment or child seats). Names are cleaned like stg_complaints so the two can join.
select
    cast(RECORD_ID as int64)                      as record_id,
    CAMPNO                                        as campaign_number,
    upper(trim(MAKETXT))                          as recall_make,
    upper(trim(MODELTXT))                         as recall_model,
    safe_cast(YEARTXT as int64)                   as model_year,      -- 9999 = unknown year
    nullif(COMPNAME, '')                          as component,
    MFGNAME                                       as manufacturer,
    INFLUENCED_BY                                 as initiated_by,    -- MFR, OVSC or ODI
    safe_cast(POTAFF as int64)                    as potentially_affected,
    safe.parse_date('%Y%m%d', RCDATE)             as report_received_date,   -- NHTSA got the defect report
    safe.parse_date('%Y%m%d', ODATE)              as owner_notification_date, -- empty until owners are told
    DO_NOT_DRIVE = 'Yes'                          as do_not_drive,
    PARK_OUTSIDE = 'Yes'                          as park_outside
from {{ source('nhtsa_raw', 'raw_recalls') }}
where RCLTYPECD = 'V'
