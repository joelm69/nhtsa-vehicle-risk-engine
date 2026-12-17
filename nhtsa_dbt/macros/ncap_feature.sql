{#- NCAP equipment flags are typed by hand ("Standard", "STANDARD", "Stanard", "Optional", "None", "No"...).
    Cleans them to Standard / Optional / None / Varies; blank, N/A, TBD and "-" become null (unknown).
    No line comments inside: the output is followed by "as <name>" on the same line. -#}
{% macro ncap_feature(col) -%}
case
    when upper(trim({{ col }})) = 'BOTH' or {{ col }} like '%/%'                then 'Varies'
    when regexp_contains(upper(trim({{ col }})), r'^STAN')                       then 'Standard'
    when regexp_contains(upper(trim({{ col }})), r'^OPTION')                     then 'Optional'
    when upper(trim({{ col }})) in ('NONE', 'NO', 'NOT EQUIPPED', 'NOT AVAILABLE') then 'None'
end
{%- endmacro %}
