"""consume() against a fake Kafka: it must wait for a slow producer and stop on the markers.

Run: uv run --no-project --with pytest --with google-cloud-bigquery --with google-cloud-storage
     --with requests python -m pytest tests/test_complaints_stream.py   (from orchestration/)
"""

import json
import sys
import types

import pytest

from include.nhtsa import complaints_stream as s


class Msg:
    def __init__(self, partition, offset, value):
        self._p, self._o, self._v = partition, offset, json.dumps(value)

    def error(self): return None
    def partition(self): return self._p
    def offset(self): return self._o
    def value(self): return self._v


class FakeConsumer:
    """Replays a script of consume() results: [] is a poll that timed out."""
    script = []

    def __init__(self, config): self.batches = list(self.script)
    def subscribe(self, topics): pass
    def consume(self, n, timeout): return self.batches.pop(0) if self.batches else []
    def commit(self, asynchronous): pass
    def committed(self, tps, timeout): return [types.SimpleNamespace(offset=0) for _ in tps]
    def get_watermark_offsets(self, tp, timeout): return (0, 0)
    def close(self): pass


@pytest.fixture
def loaded(monkeypatch):
    fake = types.ModuleType("confluent_kafka")
    fake.Consumer, fake.KafkaException, fake.TopicPartition = FakeConsumer, Exception, lambda t, i: (t, i)
    monkeypatch.setitem(sys.modules, "confluent_kafka", fake)
    rows = []
    job = types.SimpleNamespace(result=lambda: None)
    client = types.SimpleNamespace(load_table_from_json=lambda r, table, job_config: rows.extend(r) or job)
    monkeypatch.setattr(s.p, "_bq", lambda: client)
    return rows


def test_waits_for_slow_producer_and_skips_markers(loaded):
    end = {s.END_OF_STREAM: True}
    FakeConsumer.script = [
        [], [], [],                                        # producer still querying BigQuery
        [Msg(0, 0, {"complaint_id": 1}), Msg(1, 0, {"complaint_id": 2})],
        [Msg(0, 1, end), Msg(1, 1, end)],
        [],                                                # a quiet gap before the last marker
        [Msg(2, 0, {"complaint_id": 3}), Msg(2, 1, end)],
    ]
    assert s.consume() == 3
    assert [r["complaint_id"] for r in loaded] == [1, 2, 3]  # markers never reach BigQuery


def test_fails_if_producer_never_finishes(loaded, monkeypatch):
    monkeypatch.setattr(s, "MAX_WAIT_SECONDS", 0)
    FakeConsumer.script = [[Msg(0, 0, {"complaint_id": 1})]]
    with pytest.raises(RuntimeError, match="no end-of-stream marker"):
        s.consume()
