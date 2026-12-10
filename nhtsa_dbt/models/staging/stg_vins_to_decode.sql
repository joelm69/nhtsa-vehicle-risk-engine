-- Incremental decoding: sampled VINs we have never decoded. A VIN's specs never change,
-- so each VIN is sent to vPIC once. Python reads this view; SQL decides what to fetch.
select s.vin
from {{ ref('stg_vin_sample') }} s
left join (
    select distinct upper(trim(VIN)) as vin
    from {{ source('nhtsa_raw', 'raw_vpic_decoded') }}
) d using (vin)
where d.vin is null
