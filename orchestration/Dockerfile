FROM astrocrpublic.azurecr.io/runtime:3.4-1

# dbt lives in its own virtualenv so its dependencies can't clash with Airflow's.
# Versions pinned to match the local .venv (dbt-core 1.12.8 stable, not the 1.13 beta).
RUN python -m venv /usr/local/airflow/dbt_venv && \
    /usr/local/airflow/dbt_venv/bin/pip install --no-cache-dir \
        dbt-core==1.12.8 dbt-bigquery==1.12.5
