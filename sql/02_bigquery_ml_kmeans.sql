-- BigQuery ML K-Means, step by step, in DBeaver (connection: nhtsa-517016).
-- Run ONE query at a time, top to bottom: cursor in the query, then Ctrl+Enter.
-- This trains a PRACTICE model in nhtsa_staging. The real one, nhtsa_gold.vehicle_segment_kmeans,
-- is built by dbt every Sunday, so never run CREATE MODEL on that name by hand.

-- 1. TRAIN. In BigQuery ML, training a model is a SQL statement.
--    This one starts from random centres (the real model uses fixed seed vehicles).
create or replace model nhtsa_staging.practice_vehicle_kmeans
options (
    model_type = 'kmeans',
    num_clusters = 4,               -- K
    standardize_features = true     -- so pounds don't outweigh cylinders
) as
select curb_weight_lb, displacement_l, engine_cylinders, gvwr_max_lb
from nhtsa_gold.gold_vehicle_specs
where vehicle_type in ('Passenger car', 'MPV', 'Truck')
  and curb_weight_lb is not null
  and displacement_l is not null
  and engine_cylinders is not null
  and gvwr_max_lb is not null;

-- 2. WATCH IT LEARN. One row per iteration: loss falls until the centres stop moving.
select iteration, loss, duration_ms
from ML.TRAINING_INFO(model nhtsa_staging.practice_vehicle_kmeans)
order by iteration;

-- 3. SCORE IT. Lower Davies-Bouldin = tighter, better separated clusters.
select davies_bouldin_index, mean_squared_distance
from ML.EVALUATE(model nhtsa_staging.practice_vehicle_kmeans);

-- 4. OPEN THE CLUSTERS. The centre of each cluster: this is what we name them from.
select
    centroid_id,
    round(max(if(feature = 'curb_weight_lb',   numerical_value, null)))    as curb_weight_lb,
    round(max(if(feature = 'displacement_l',   numerical_value, null)), 1) as displacement_l,
    round(max(if(feature = 'engine_cylinders', numerical_value, null)), 1) as engine_cylinders,
    round(max(if(feature = 'gvwr_max_lb',      numerical_value, null)))    as gvwr_max_lb
from ML.CENTROIDS(model nhtsa_staging.practice_vehicle_kmeans)
group by centroid_id
order by centroid_id;

-- 5. USE IT. Give each vehicle its nearest centre, then compare with the real segments.
select p.centroid_id, s.vehicle_segment, count(*) as vehicles
from ML.PREDICT(
    model nhtsa_staging.practice_vehicle_kmeans,
    (
        select vin, curb_weight_lb, displacement_l, engine_cylinders, gvwr_max_lb
        from nhtsa_gold.gold_vehicle_specs
    )
) as p
join nhtsa_gold.gold_vehicle_segments as s using (vin)
group by p.centroid_id, s.vehicle_segment
order by p.centroid_id, vehicles desc;
