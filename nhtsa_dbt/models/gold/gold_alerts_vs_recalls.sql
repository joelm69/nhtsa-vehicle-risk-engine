-- One row = one vehicle-month with at least 20 complaints and a year of history: the alerts,
-- plus ordinary months to compare them with. Did complaints jump before a recall for the same
-- part (early warning) or after one (reaction)? Ordinary months show how often that happens by chance.
-- shortcut: matches on make, model and part group, not model year; add model years if mismatches show up.
with months as (
    select make, model, received_month, complaints, normal_complaints, z_score, is_alert
    from {{ ref('gold_complaints_alerts') }}
    where complaints >= 20
),
-- NHTSA names parts differently in complaints and recalls ("ENGINE" vs "ENGINE AND ENGINE
-- COOLING:EXHAUST..."), so both map their top-level system to a shared group in the seed.
-- Unknown parts have no group and never match.
complaint_parts as (
    select
        c.complaint_make                     as make,
        c.complaint_model                    as model,
        date_trunc(c.date_received, month)   as received_month,
        g.part_group,
        count(distinct c.odi_number)         as part_complaints
    from {{ ref('stg_complaints') }} as c
    join {{ ref('part_groups') }} as g
        on g.system = trim(split(c.component, ':')[offset(0)])
    where not c.mentions_recall   -- the same complaints the detector counts
      and c.model_year between {{ var('latest_model_year') }} - {{ var('window_years') }} + 1
                           and {{ var('latest_model_year') }}
    group by 1, 2, 3, 4
),
-- The parts a month is mostly about: at least a quarter of its complaints
main_parts as (
    select m.make, m.model, m.received_month, p.part_group
    from months as m
    join complaint_parts as p using (make, model, received_month)
    where p.part_complaints >= 0.25 * m.complaints
),
-- stg_recalls has one row per campaign, model year and component: one row per campaign and part group here
campaigns as (
    select
        r.campaign_number,
        r.recall_make                as make,
        r.recall_model               as model,
        g.part_group,
        min(r.report_received_date)  as reported,
        min(r.component)             as component,
        max(r.potentially_affected)  as potentially_affected
    from {{ ref('stg_recalls') }} as r
    join {{ ref('part_groups') }} as g
        on g.system = trim(split(r.component, ':')[offset(0)])
    group by 1, 2, 3, 4
),
-- A same-part recall reported up to 90 days before the month, or during it, can explain the jump.
-- shortcut: within the month we can't tell which came first, so it counts as a reaction.
recall_before as (
    select
        p.make, p.model, p.received_month,
        -- Latest first; on the same day, the recall covering the most vehicles
        array_agg(struct(c.campaign_number, c.reported, c.component, c.potentially_affected)
                  order by c.reported desc, c.potentially_affected desc limit 1)[offset(0)] as recall
    from main_parts as p
    join campaigns as c using (make, model, part_group)
    where c.reported between date_sub(p.received_month, interval 90 day) and last_day(p.received_month)
    group by 1, 2, 3
),
-- The first same-part recall in the 12 months after the month
recall_after as (
    select
        p.make, p.model, p.received_month,
        array_agg(struct(c.campaign_number, c.reported, c.component, c.potentially_affected)
                  order by c.reported, c.potentially_affected desc limit 1)[offset(0)] as recall
    from main_parts as p
    join campaigns as c using (make, model, part_group)
    where c.reported > last_day(p.received_month)
      and c.reported <= date_add(last_day(p.received_month), interval 365 day)
    group by 1, 2, 3
),
main_part_list as (
    select make, model, received_month, string_agg(part_group, ', ' order by part_group) as main_parts
    from main_parts
    group by 1, 2, 3
)
select
    m.make,
    m.model,
    m.received_month,
    m.is_alert,
    m.complaints,
    m.normal_complaints,
    m.z_score,
    l.main_parts,
    b.recall.campaign_number                       as recall_before_campaign,
    b.recall.reported                              as recall_before_date,
    b.recall.component                             as recall_before_component,
    b.recall.potentially_affected                  as recall_before_vehicles,
    f.recall.campaign_number                       as recall_after_campaign,
    f.recall.reported                              as recall_after_date,
    f.recall.component                             as recall_after_component,
    f.recall.potentially_affected                  as recall_after_vehicles,
    -- Lead time only counts when no recall came first
    if(b.recall is null, date_diff(f.recall.reported, m.received_month, month), null) as lead_months,
    case
        when b.recall is not null then 'reaction'
        when f.recall is not null then 'early_warning'
        -- Less than a year of recall data after the month: a recall may still come
        when date_add(last_day(m.received_month), interval 365 day)
             > (select max(report_received_date) from {{ ref('stg_recalls') }}) then 'too_recent'
        else 'no_recall'
    end                                            as outcome
from months as m
left join main_part_list as l using (make, model, received_month)
left join recall_before as b using (make, model, received_month)
left join recall_after  as f using (make, model, received_month)
