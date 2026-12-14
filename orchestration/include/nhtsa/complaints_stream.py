"""Kafka simulation: replay past complaints in date order, as if they were arriving live.

BigQuery stg_complaints -> producer -> topic "complaints" -> consumer -> raw_complaints_stream

The messages come from staging, so narratives, locations and dealer details never enter Kafka.
No Airflow imports, so the same functions can run elsewhere.
"""

import json
import os
import time
from itertools import groupby

from include.nhtsa import vpic_pipeline as p

BOOTSTRAP = os.environ.get("KAFKA_BOOTSTRAP", "kafka:9092")
TOPIC = "complaints"
PARTITIONS = 3
GROUP = "bigquery-loader"
BATCH_SIZE = 2000
IDLE_SECONDS = 30  # the consumer stops after this long with no new message
RAW_STREAM = f"{p.PROJECT}.nhtsa_raw.raw_complaints_stream"

# Column -> type. The last two say where in Kafka each row came from.
FIELDS = {
    "complaint_id": "INT64", "odi_number": "STRING", "complaint_make": "STRING",
    "complaint_model": "STRING", "model_year": "INT64", "vin": "STRING", "crash": "BOOL",
    "fire": "BOOL", "injured": "INT64", "deaths": "INT64", "component": "STRING",
    "fail_date": "DATE", "date_received": "DATE",
}
KAFKA_FIELDS = {"kafka_partition": "INT64", "kafka_offset": "INT64"}


def create_topic():
    """Create the topic if it isn't there yet."""
    from confluent_kafka import KafkaError, KafkaException
    from confluent_kafka.admin import AdminClient, NewTopic

    admin = AdminClient({"bootstrap.servers": BOOTSTRAP})
    try:
        admin.create_topics([NewTopic(TOPIC, PARTITIONS, 1)])[TOPIC].result(timeout=30)
        print(f"created topic {TOPIC} with {PARTITIONS} partitions")
    except KafkaException as e:
        if e.args[0].code() != KafkaError.TOPIC_ALREADY_EXISTS:
            raise
        print(f"topic {TOPIC} already exists")


def produce(start_date, end_date, seconds_per_day):
    """Send every complaint received from start_date to end_date, one simulated day at a time."""
    from confluent_kafka import Producer
    from google.cloud import bigquery

    rows = p._bq().query(
        f"select {', '.join(FIELDS)} from `{p.PROJECT}.nhtsa_staging.stg_complaints` "
        "where date_received between @start and @end order by date_received, complaint_id",
        job_config=bigquery.QueryJobConfig(query_parameters=[
            bigquery.ScalarQueryParameter("start", "DATE", start_date),
            bigquery.ScalarQueryParameter("end", "DATE", end_date),
        ]),
    ).result()

    failed = []
    producer = Producer({"bootstrap.servers": BOOTSTRAP, "enable.idempotence": True})
    sent = 0
    for day, complaints in groupby(rows, key=lambda r: r["date_received"]):
        n = 0
        for row in complaints:
            # Same key = same partition, so one vehicle's complaints stay in order
            producer.produce(
                TOPIC,
                key=f"{row['complaint_make']}|{row['complaint_model']}",
                value=json.dumps(dict(row), default=str),
                on_delivery=lambda err, msg: failed.append(err) if err else None,
            )
            producer.poll(0)
            n += 1
        if producer.flush(60) or failed:
            raise RuntimeError(f"{day}: not every message was delivered {failed[:3]}")
        sent += n
        print(f"{day}: {n} complaints sent")
        time.sleep(seconds_per_day)
    print("Total sent:", sent)
    return sent


def consume():
    """Load messages into BigQuery in small batches until the topic goes quiet.

    The offset is committed only AFTER BigQuery has the batch. A crash in between means the batch
    is read again (at-least-once), never lost. stg_complaints_stream removes the duplicates."""
    from confluent_kafka import Consumer, KafkaException, TopicPartition
    from google.cloud import bigquery

    client = p._bq()
    config = bigquery.LoadJobConfig(
        schema=[bigquery.SchemaField(n, t) for n, t in (FIELDS | KAFKA_FIELDS).items()],
        write_disposition=bigquery.WriteDisposition.WRITE_APPEND,
    )
    consumer = Consumer({
        "bootstrap.servers": BOOTSTRAP,
        "group.id": GROUP,
        "auto.offset.reset": "earliest",
        "enable.auto.commit": False,
    })
    loaded = 0
    try:
        consumer.subscribe([TOPIC])
        while messages := consumer.consume(BATCH_SIZE, timeout=IDLE_SECONDS):
            rows = []
            for m in messages:
                if m.error():
                    raise KafkaException(m.error())
                rows.append(json.loads(m.value()) | {
                    "kafka_partition": m.partition(), "kafka_offset": m.offset()})
            client.load_table_from_json(rows, RAW_STREAM, job_config=config).result()
            consumer.commit(asynchronous=False)
            loaded += len(rows)
            print(f"loaded {len(rows)} (total {loaded})")

        # A quiet topic and a stuck consumer look the same, so check that nothing is left unread
        lag = 0
        for tp in consumer.committed([TopicPartition(TOPIC, i) for i in range(PARTITIONS)], timeout=30):
            low, high = consumer.get_watermark_offsets(tp, timeout=30)
            lag += high - max(tp.offset, low)
        if lag:
            raise RuntimeError(f"stopped with {lag} messages still unread")
    finally:
        consumer.close()
    print("Total loaded:", loaded, "| lag: 0")
    return loaded
