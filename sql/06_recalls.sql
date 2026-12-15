-- Recalls in DBeaver (connection: nhtsa-517016). Run one query at a time: Ctrl+Enter.

-- 1. Reconcile: staging keeps only vehicle recalls (RCLTYPECD 'V'). The two numbers must match.
select
    (select count(*) from nhtsa_raw.raw_recalls where RCLTYPECD = 'V') as raw_vehicle_rows,
    (select count(*) from nhtsa_staging.stg_recalls)                    as staging_rows;

-- 2. Ford Bronco Sport recalls reported since October 2026, one row per campaign.
select
    campaign_number,
    component,
    report_received_date,
    owner_notification_date,
    potentially_affected,
    string_agg(distinct cast(model_year as string), ', ' order by cast(model_year as string)) as model_years
from nhtsa_staging.stg_recalls
where recall_make = 'FORD'
  and recall_model = 'BRONCO SPORT'
  and report_received_date >= '2026-10-01'
group by campaign_number, component, report_received_date, owner_notification_date, potentially_affected
order by report_received_date desc;

-- 3. Base rate: do alert months come before a same-part recall more often than ordinary months?
--    Months less than a year old are left out: their recall may not have happened yet.
select
    is_alert,
    count(*)                                  as months,
    countif(outcome = 'reaction')             as reactions,
    countif(outcome = 'early_warning')        as early_warnings,
    countif(outcome = 'no_recall')            as no_recall,
    round(avg(lead_months), 1)                as avg_lead_months
from nhtsa_gold.gold_alerts_vs_recalls
where outcome != 'too_recent'
group by is_alert;

-- 4. The same, by alert strength. Strong alerts (z 10+): 36 of 94 early warnings vs 556 of 1,820
--    ordinary months. Two-proportion z-test: z = 1.59, p = 0.11, so not significant.
select
    case when not is_alert then 'a. not alert'
         when z_score < 5  then 'b. z 3-5'
         when z_score < 10 then 'c. z 5-10'
         else 'd. z 10+' end                  as strength,
    count(*)                                  as months,
    countif(outcome = 'early_warning')        as early_warnings,
    round(100 * countif(outcome = 'early_warning') / count(*)) as pct_early_warning
from nhtsa_gold.gold_alerts_vs_recalls
where outcome != 'too_recent'
group by strength
order by strength;
