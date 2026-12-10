-- Singular test (error): every K-Means cluster must get its own name. If a retrain produces
-- clusters that the naming rules can't tell apart, two clusters share a name: stop the build
-- before mislabelled segments reach the dashboard.
select vehicle_segment, count(distinct centroid_id) as clusters
from {{ ref('gold_vehicle_segments') }}
group by vehicle_segment
having count(distinct centroid_id) > 1
