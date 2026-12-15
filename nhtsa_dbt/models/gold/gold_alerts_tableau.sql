-- Feeds the complaints Tableau dashboard (Google Sheet tab alerts_monthly). One row = one make,
-- model and month, only for vehicles with at least one alert: all 116k vehicle-months would be
-- close to the 9 MB Sheet budget, and a vehicle that never alerted has nothing to show.
select
    make,
    model,
    received_month,
    complaints,          -- not mentioning a recall: what the detector counts
    all_complaints,
    normal_complaints,
    z_score,
    is_alert
from {{ ref('gold_complaints_alerts') }}
where (make, model) in (
    select (make, model) from {{ ref('gold_complaints_alerts') }} where is_alert
)
