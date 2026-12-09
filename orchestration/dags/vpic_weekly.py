"""Week 1 DAG: vPIC vehicle specs, end to end, once a week.

complaints VIN sample -> vPIC batch decode -> GCS (immutable) -> BigQuery raw
-> dbt build (staging + gold + tests) -> Google Sheet -> Tableau Public (daily sync)

Scale up by triggering with config {"vins_per_car": 30} instead of the default 8.
"""

from datetime import timedelta

import pendulum
from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import Param, dag, task

from include.nhtsa import vpic_pipeline as p

DBT = (
    "/usr/local/airflow/dbt_venv/bin/dbt build "
    "--project-dir /usr/local/airflow/nhtsa_dbt "
    "--target-path /tmp/dbt_target --log-path /tmp/dbt_logs"  # keep build output out of the repo
)


@dag(
    dag_id="vpic_weekly",
    schedule="@weekly",  # specs barely change: weekly matches the data's pace
    start_date=pendulum.datetime(2026, 12, 1, tz="UTC"),
    catchup=False,
    max_active_runs=1,
    default_args={"retries": 2, "retry_delay": timedelta(minutes=2)},
    # 8 = walking-skeleton sample; 1000 = effectively every complaint VIN per car-year
    params={"vins_per_car": Param(8, type="integer", minimum=1, maximum=1000)},
    tags=["nhtsa", "week1", "vpic"],
)
def vpic_weekly():
    @task
    def run_prefix(**context):
        """One GCS folder per run, e.g. ingest_date=2026-12-09/run=143501."""
        t = context["dag_run"].run_after
        return f"ingest_date={t:%Y-%m-%d}/run={t:%H%M%S}"

    @task
    def sample_vins(prefix, params=None):
        return p.sample_complaint_vins(prefix, params["vins_per_car"])

    @task
    def decode(prefix, vin_list_path):
        return p.decode_vins(prefix, vin_list_path)

    @task
    def load_raw(decoded):
        return p.load_raw(decoded)

    dbt_build = BashOperator(task_id="dbt_build", bash_command=DBT)

    @task
    def export_sheet():
        return p.export_gold_to_sheet()

    prefix = run_prefix()
    decoded = decode(prefix, sample_vins(prefix))
    load_raw(decoded) >> dbt_build >> export_sheet()


vpic_weekly()
