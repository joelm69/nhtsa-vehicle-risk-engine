"""Kafka simulation DAG: the producer and the consumer run at the same time.

create_topic -> [produce, consume] -> dbt_build_stream
Run by hand: choose the dates to replay when you trigger it.
"""

import pendulum
from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import Param, dag, task

from include.nhtsa import complaints_stream as s


@dag(
    dag_id="complaints_stream",
    schedule=None,
    start_date=pendulum.datetime(2026, 12, 14, tz="Africa/Nairobi"),
    max_active_runs=1,
    # No retries: a retried producer would start after the consumer has already stopped.
    params={
        "start_date": Param("2026-11-01", type="string", format="date"),
        "end_date": Param("2026-11-30", type="string", format="date"),
        "seconds_per_day": Param(1, type="integer", minimum=0, maximum=10),
    },
    tags=["nhtsa", "complaints", "kafka"],
)
def complaints_stream():
    @task
    def create_topic():
        s.create_topic()

    @task
    def produce(params=None):
        return s.produce(params["start_date"], params["end_date"], params["seconds_per_day"])

    @task
    def consume():
        return s.consume()

    dbt_build_stream = BashOperator(
        task_id="dbt_build_stream",
        bash_command=(
            "/usr/local/airflow/dbt_venv/bin/dbt build --select stg_complaints_stream "
            "--project-dir /usr/local/airflow/nhtsa_dbt "
            "--target-path /tmp/dbt_target_stream --log-path /tmp/dbt_logs_stream"
        ),
    )

    create_topic() >> [produce(), consume()] >> dbt_build_stream


complaints_stream()
