-- What the Tableau Sheet receives: every gold vehicle plus its segment.
-- New columns go at the END (Tableau's Sheet connection breaks if existing columns shift).
select
    s.*,
    case
        when seg.vehicle_segment is not null      then seg.vehicle_segment
        when s.vehicle_type = 'Motorcycle'        then 'Motorcycle (not segmented)'
        else 'Missing specs'
    end as vehicle_segment
from {{ ref('gold_vehicle_specs') }} s
left join {{ ref('gold_vehicle_segments') }} seg using (vin)
