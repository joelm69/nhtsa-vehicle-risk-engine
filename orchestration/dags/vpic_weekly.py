"""Pipeline DAG (ELT), manual dev copy of the Cloud Run job: every make and model, from NHTSA's bulk complaint files.

land_complaints -> load_raw_complaints -> dbt_sample -> decode_new_vins -> load_raw_vpic
-> dbt_build -> export_sheet -> (Tableau Public syncs the Sheet daily)

Python only downloads files and calls vPIC. dbt does the selecting: it samples
`vins_per_model_year` VINs per make-model-year and lists the ones never decoded before,
so the first run is long (~1 h) and weekly runs only decode new VINs.
"""

from datetime import timedelta

import pendulum
from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import Param, dag, task

from include.nhtsa import vpic_pipeline as p

DBT = (
    "/usr/local/airflow/dbt_venv/bin/dbt {cmd} "
    "--project-dir /usr/local/airflow/nhtsa_dbt "
    "--target-path /tmp/dbt_target --log-path /tmp/dbt_logs "  # keep build output out of the repo
    "--vars '{{\"vins_per_model_year\": {{{{ params.vins_per_model_year }}}}}}'"
)


@dag(
    dag_id="vpic_weekly",
    schedule=None,  # manual only: production is the Cloud Run job (Cloud Scheduler, Sun 03:00 Nairobi)
    start_date=pendulum.datetime(2026, 12, 1, tz="UTC"),
    catchup=False,
    max_active_runs=1,
    default_args={"retries": 2, "retry_delay": timedelta(minutes=2)},
    params={"vins_per_model_year": Param(5, type="integer", minimum=1, maximum=100)},
    tags=["nhtsa", "week1", "vpic", "complaints"],
)
def vpic_weekly():
    @task
    def run_prefix(**context):
        """One GCS folder per run, e.g. ingest_date=2026-12-09/run=143501."""
        t = context["dag_run"].run_after
        return f"ingest_date={t:%Y-%m-%d}/run={t:%H%M%S}"

    @task(execution_timeout=timedelta(minutes=45))
    def land_complaints(prefix):
        return p.land_complaints(prefix)

    @task
    def load_raw_complaints(landed):
        return p.load_raw_complaints(landed)

    # dbt picks the VINs: complaints -> sample -> "never decoded" list (plus their tests)
    dbt_sample = BashOperator(
        task_id="dbt_sample",
        bash_command=DBT.format(
            # cautious: skip tests that also depend on gold (gold is rebuilt later in dbt_build)
            cmd="build --select stg_complaints stg_vin_sample stg_vins_to_decode --indirect-selection cautious"
        ),
    )

    @task(execution_timeout=timedelta(hours=3))
    def decode_new_vins(prefix):
        return p.decode_new_vins(prefix)

    @task
    def load_raw_vpic(decoded):
        return p.load_raw_vpic(decoded)

    dbt_build = BashOperator(task_id="dbt_build", bash_command=DBT.format(cmd="build"))

    @task
    def export_sheet():
        return p.export_gold_to_sheet()

    prefix = run_prefix()
    loaded = load_raw_complaints(land_complaints(prefix))
    decoded = decode_new_vins(prefix)
    loaded >> dbt_sample >> decoded
    load_raw_vpic(decoded) >> dbt_build >> export_sheet()


vpic_weekly()
