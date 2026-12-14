-- Run in DBeaver (connection: nhtsa-517016). Put the cursor in a query, then Ctrl+Enter.
-- Question: did Sunday's automatic run load what its log says it loaded?
-- Log says: 48 new VINs decoded, raw vPIC table now 22,397 rows, 16,405 rows sent to the Sheet.

-- 1. Row count at each hop
select '1 raw_vpic_decoded' as hop, count(*) as row_count from nhtsa_raw.raw_vpic_decoded
union all
select '2 stg_vin_sample', count(*) from nhtsa_staging.stg_vin_sample
union all
select '3 gold_vehicle_specs', count(*) from nhtsa_gold.gold_vehicle_specs
union all
select '4 gold_vehicles_tableau', count(*) from nhtsa_gold.gold_vehicles_tableau
order by hop;

-- 2. Vehicles per segment (before Sunday: 6,140 / 4,135 / 1,260 / 343)
select vehicle_segment, count(*) as vehicles
from nhtsa_gold.gold_vehicles_tableau
group by vehicle_segment
order by vehicles desc;
