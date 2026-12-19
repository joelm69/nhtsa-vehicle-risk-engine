-- Vehicle risk rating from public safety data. One row = one NCAP-rated make, model and model year.
-- Three ratings, each 0-100, 100 = riskiest among the rated vehicles (percentile rank). The overall score is NOT here:
-- it depends on how much each rating should count, which is the viewer's choice (weight sliders in Tableau).
-- Not a premium and not the chance of a crash: nobody publishes how many of each vehicle are on the road, or claim costs.
-- Null rating = unknown, never safe.
-- "Harm to others" was tested and left out: it is the mirror image of severity (rank correlation -0.997, both are weight).
{% set min_complaints_weight = 50 %}

with coef as (
    select
        max(if(term = 'curb_weight_lb', coefficient, null)) as weight,
        max(if(term = 'vehicle_age', coefficient, null))    as age,
        -- the same crash for every vehicle, so only the vehicle moves the number: hit at the front by an SUV,
        -- 45 mph urban road in daylight, male driver aged 40
        sum(case
            when term = 'intercept'                                         then coefficient
            when term = 'driver_age'                                        then coefficient * 40
            when term = 'driver_age_squared'                                then coefficient * 40 * 40
            when term = 'speed_limit_mph'                                   then coefficient * 45
            when term = 'other_vehicle_type' and category = 'SUV'           then coefficient
            when term = 'driver_sex' and category = 'Male'                  then coefficient
            when term in ('is_rural', 'is_dark') and lower(category) = 'false' then coefficient
            when term = 'impact_side' and category = 'Front'                then coefficient
            else 0 end)                                                     as same_crash
    from {{ ref('severity_model_coefficients') }}
),
type_coef as (
    select category as vehicle_type, coefficient from {{ ref('severity_model_coefficients') }} where term = 'vehicle_type'
),
vehicles as (
    select
        regexp_replace(upper(make), r'[^A-Z0-9]', '')  as make_key,
        regexp_replace(upper(model), r'[^A-Z0-9]', '') as model_key,
        make, model, model_year, overall_stars,
        (frontal_stars + side_stars + rollover_stars) / 3 as avg_stars,   -- finer than the overall stars: 98% are 4 or 5
        case body_type when 'PASSENGER CAR' then 'Car' when 'TRUCK' then 'Pickup' when 'VAN' then 'Van' when 'SUV' then 'SUV' end as vehicle_type
    from {{ ref('gold_ncap_vs_complaints') }}
),
weights as (
    select make_key, model_key, model_year, round(avg(curb_weight_lb)) as curb_weight_lb
    from {{ ref('stg_ncap') }} where curb_weight_lb > 0 group by 1, 2, 3
),
complaints as (
    -- one row per complaint first (raw has one per faulty part). Serious = a crash, fire, injury or death reported
    select make_key, model_key, model_year, count(*) as complaints, countif(serious) as serious_complaints
    from (
        select
            regexp_replace(upper(complaint_make), r'[^A-Z0-9]', '')  as make_key,
            regexp_replace(upper(complaint_model), r'[^A-Z0-9]', '') as model_key,
            model_year, odi_number,
            logical_or(coalesce(crash, false) or coalesce(fire, false) or coalesce(injured, 0) > 0 or coalesce(deaths, 0) > 0) as serious
        from {{ ref('stg_complaints') }}
        group by 1, 2, 3, 4
    )
    group by 1, 2, 3
),
recalls as (
    select regexp_replace(recall_make, r'[^A-Z0-9]', '') as make_key, regexp_replace(recall_model, r'[^A-Z0-9]', '') as model_key,
           model_year, count(distinct campaign_number) as recall_campaigns
    from {{ ref('stg_recalls') }} group by 1, 2, 3
),
recall_names as (select distinct make_key, model_key from recalls),
measures as (
    select
        v.*,
        w.curb_weight_lb,
        1 / (1 + exp(-(k.same_crash + t.coefficient + k.weight * w.curb_weight_lb
             + k.age * greatest(extract(year from current_date()) - v.model_year, 0)))) as driver_death_chance,
        c.complaints,
        c.serious_complaints,
        -- few complaints say little: pull the share towards the average, as if {{ min_complaints_weight }} average complaints were added
        safe_divide(c.serious_complaints + {{ min_complaints_weight }} * avg_share, c.complaints + {{ min_complaints_weight }}) as serious_share,
        -- 0 only when the model name is known in the recall file; otherwise we can't tell "none" from "different name"
        if(n.model_key is null, null, coalesce(r.recall_campaigns, 0)) as recall_campaigns
    from vehicles v
    cross join coef k
    cross join (select safe_divide(sum(x.serious_complaints), sum(x.complaints)) as avg_share from complaints as x join vehicles using (make_key, model_key, model_year))
    left join type_coef t using (vehicle_type)
    left join weights w using (make_key, model_key, model_year)
    left join complaints c using (make_key, model_key, model_year)
    left join recalls r using (make_key, model_key, model_year)
    left join recall_names n using (make_key, model_key)
),
ranked as (
    -- partition on "is null" so unknown vehicles don't push the others up; complaints and recalls are compared
    -- within a model year, because older cars have had longer to collect them
    select *,
        if(driver_death_chance is null, null, 100 * percent_rank() over (partition by driver_death_chance is null order by driver_death_chance)) as severity,
        if(serious_share is null, null, 100 * percent_rank() over (partition by serious_share is null, model_year order by serious_share))       as serious_rank,
        if(recall_campaigns is null, null, 100 * percent_rank() over (partition by recall_campaigns is null, model_year order by recall_campaigns)) as recall_rank,
        if(avg_stars is null, null, 100 * percent_rank() over (partition by avg_stars is null order by avg_stars desc))                         as crash_test
    from measures
)
select
    make, model, model_year, vehicle_type,
    round(severity, 1)                                                   as severity_rating,
    -- average of the two ranks. Null without any matched complaint: a model too new to have complaints has no recalls yet
    -- either, and would look like the safest of all. Where only the recall name is unknown, complaints stand alone.
    round(if(recall_rank is null, serious_rank, (serious_rank + recall_rank) / 2), 1) as defects_rating,
    round(crash_test, 1)                                                 as crash_test_rating,
    curb_weight_lb,
    round(100 * driver_death_chance, 1)                                  as driver_death_pct_same_crash,
    complaints,
    serious_complaints,
    recall_campaigns,
    overall_stars,
    round(avg_stars, 2)                                                  as avg_stars
from ranked
