-- One row per complaint record that came through Kafka. Delivery is at-least-once and a date range
-- can be replayed, so the same complaint_id can arrive twice: keep the first arrival.
-- (One complaint always has the same key, so its copies share a partition and offsets compare.)
select *
from {{ source('nhtsa_raw', 'raw_complaints_stream') }}
qualify row_number() over (partition by complaint_id order by kafka_offset) = 1
