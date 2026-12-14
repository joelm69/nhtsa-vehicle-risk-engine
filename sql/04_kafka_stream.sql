-- Kafka stream in DBeaver (connection: nhtsa-517016). Run one query at a time: Ctrl+Enter.

-- 1. The test days, 30 and 31 October, were sent twice.
--    How many rows are in raw, and how many are left in staging?
select
    (select count(*)
     from nhtsa_raw.raw_complaints_stream
     where date_received between '2026-10-30' and '2026-10-31') as raw_rows,
    (select count(*)
     from nhtsa_staging.stg_complaints_stream
     where date_received between '2026-10-30' and '2026-10-31') as staging_rows;

-- 2. After your November run: did every complaint make it through Kafka?
--    batch_rows comes from the bulk files, stream_rows came through Kafka. They must match.
select
    (select count(*)
     from nhtsa_staging.stg_complaints
     where date_received between '2026-11-01' and '2026-11-30') as batch_rows,
    (select count(*)
     from nhtsa_staging.stg_complaints_stream
     where date_received between '2026-11-01' and '2026-11-30') as stream_rows;

-- 3. How many partitions does each vehicle use? The key is make|model, so it must be 1.
select
    complaint_make,
    complaint_model,
    count(*) as messages,
    count(distinct kafka_partition) as partitions_used
from nhtsa_raw.raw_complaints_stream
group by complaint_make, complaint_model
order by messages desc
limit 10;
