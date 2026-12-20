# Pipeline code

- `include/nhtsa`: the Python that collects, loads and exports the data. The weekly cloud job uses this code.
- `dags`: Airflow versions for running the same steps by hand on a laptop, plus the Kafka practice stream.
- `tests`: Python tests.

See the [main README](../README.md) for the whole project.
