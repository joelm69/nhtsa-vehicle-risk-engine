"""Complaints DAG (manual): rebuild and test the gold complaints tables from raw_complaints.

It does not download anything. The Sunday 03:00 Cloud Run job already lands the bulk files, and
every landing adds another full copy to the bucket (5 GB free tier).
"""

import pendulum
from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import dag


@dag(
    dag_id="complaints_weekly",
    schedule=None,  # manual only: the Cloud Run job already rebuilds everything on Sunday
    start_date=pendulum.datetime(2026, 12, 14, tz="Africa/Nairobi"),
    catchup=False,
    max_active_runs=1,
    default_args={"retries": 2, "retry_delay": pendulum.duration(minutes=2)},
    tags=["nhtsa", "complaints"],
)
def complaints_weekly():
    BashOperator(
        task_id="dbt_build_complaints",
        bash_command=(
            "/usr/local/airflow/dbt_venv/bin/dbt build "
            "--select stg_complaints stg_recalls gold_complaints_monthly+ "
            "--project-dir /usr/local/airflow/nhtsa_dbt "
            "--target-path /tmp/dbt_target_complaints --log-path /tmp/dbt_logs_complaints"
        ),
    )


complaints_weekly()
