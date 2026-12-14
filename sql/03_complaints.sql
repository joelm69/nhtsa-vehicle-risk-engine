-- Gold complaints in DBeaver (connection: nhtsa-517016). Run one query at a time: Ctrl+Enter.

-- 1. Reconcile: part rows, complaints in staging, complaints in gold. The last two must match.
select
    (select count(*)
     from nhtsa_staging.stg_complaints
     where model_year between 2017 and 2026) as part_rows,
    (select count(distinct format('%t', (odi_number, complaint_make, complaint_model, model_year)))
     from nhtsa_staging.stg_complaints
     where model_year between 2017 and 2026) as staging_complaints,
    (select sum(complaints)
     from nhtsa_gold.gold_complaints_monthly) as gold_complaints;

-- 2. Which models have the highest share of complaints involving fire?
--    This is a share of complaints, NOT the chance that a vehicle catches fire.
select
    make,
    model,
    sum(complaints) as total_complaints,
    sum(fires) as total_fires,
    round(100 * sum(fires) / sum(complaints), 1) as fire_share_of_complaints_pct
from nhtsa_gold.gold_complaints_monthly
group by make, model
having total_complaints >= 500    -- a share from a few complaints is mostly noise
order by fire_share_of_complaints_pct desc
limit 15;
