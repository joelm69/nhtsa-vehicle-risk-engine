{# NHTSA's files spell models differently (F-250 SD / F250 / F-250 CREW CAB; C300 / C-CLASS). Takes a make key and a model
   key (letters and digits only) and returns one family key, so complaints, recalls, crash tests and FARS can join.
   Hybrids join their petrol version because FARS mostly records both under one name. #}
{% macro model_family(make_key, model_key) %}
{%- set m -%}
regexp_replace(regexp_replace({{ model_key }}, r'^REDUNDANT', ''), r'(.)(PLUGINHYBRID|HYBRID|ENERGI|PHEV|HEV|DIESEL)$', r'\1')
{%- endset -%}
case
    when {{ make_key }} in ('CHEVROLET', 'GMC') and regexp_contains({{ m }}, r'^(SILVERADO|SIERRA)(HD|2500|3500)')
        then concat(regexp_extract({{ m }}, r'^(SILVERADO|SIERRA)'), 'HD')
    when {{ make_key }} in ('CHEVROLET', 'GMC') and regexp_contains({{ m }}, r'^(SILVERADO|SIERRA)($|1500|LT|LD|LIMITED|DENALI)')
        then concat(regexp_extract({{ m }}, r'^(SILVERADO|SIERRA)'), '1500')
    when {{ make_key }} in ('CHEVROLET', 'GMC') and regexp_contains({{ m }}, r'^(EXPRESS|SAVANA|SUBURBAN|YUKONXL)')
        then regexp_extract({{ m }}, r'^(EXPRESS|SAVANA|SUBURBAN|YUKONXL)')
    when {{ make_key }} = 'FORD' and regexp_contains({{ m }}, r'^F[1-3]50') and not regexp_contains({{ m }}, r'LIGHTNING')
        then substr({{ m }}, 1, 4)
    when {{ make_key }} = 'FORD' and regexp_contains({{ m }}, r'^EXPEDITION') then 'EXPEDITION'
    when {{ make_key }} = 'FORD' and regexp_contains({{ m }}, r'^TRANSIT') and not regexp_contains({{ m }}, r'CONNECT|ELECTRIC') then 'TRANSIT'
    when {{ make_key }} = 'RAM' and regexp_contains({{ m }}, r'^PROMASTER') and {{ m }} != 'PROMASTERCITY' then 'PROMASTER'
    when {{ make_key }} = 'RAM' and regexp_contains({{ m }}, r'^[1-3]500') then substr({{ m }}, 1, 4)
    when {{ make_key }} = 'JEEP' and regexp_contains({{ m }}, r'^WRANGLER') then 'WRANGLER'
    when {{ make_key }} = 'NISSAN' then regexp_replace({{ m }}, r'(CREW|KING)CAB$', '')
    when {{ make_key }} = 'MERCEDESBENZ' and regexp_contains({{ m }}, r'^SPRINTER') then 'SPRINTER'
    when {{ make_key }} = 'MERCEDESBENZ' and regexp_contains({{ m }}, r'^(GLA|GLB|GLC|GLE|GLS|CLA|CLS|A|C|E|G|S)(CLASS|[0-9]|$)')
        then concat(regexp_extract({{ m }}, r'^(GLA|GLB|GLC|GLE|GLS|CLA|CLS|A|C|E|G|S)'), 'CLASS')
    when {{ make_key }} = 'LEXUS' then regexp_replace({{ m }}, r'^(CT|ES|GS|GX|IS|LC|LS|LX|NX|RC|RX|UX)[0-9].*$', r'\1')
    when {{ make_key }} = 'BMW' then regexp_replace({{ m }}, r'^([2-8])([0-9]{2}(I|E|LI)|SERIES).*$', r'\1SERIES')
    else {{ m }}
end
{% endmacro %}
