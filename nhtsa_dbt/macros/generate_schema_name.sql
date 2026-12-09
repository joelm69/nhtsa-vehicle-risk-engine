-- By default dbt builds custom schemas as "<target schema>_<custom schema>"
-- (e.g. nhtsa_staging_nhtsa_gold). This override uses the custom schema name as-is,
-- so models land in exactly nhtsa_staging and nhtsa_gold.
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
