# Slim production image for the Cloud Run Job (not the ~2 GB Astro image).
# Build from the repo root:  docker build --platform linux/amd64 -f cloudrun/Dockerfile .
FROM python:3.12-slim

# dbt in its own virtualenv so its dependencies can't clash with the pipeline's
RUN python -m venv /opt/dbt && \
    /opt/dbt/bin/pip install --no-cache-dir dbt-core==1.12.8 dbt-bigquery==1.12.5

WORKDIR /app
COPY orchestration/requirements.txt /tmp/requirements.txt
RUN grep -v astro-run-dag /tmp/requirements.txt > /tmp/req.txt && \
    pip install --no-cache-dir -r /tmp/req.txt

COPY orchestration/include /app/include
COPY nhtsa_dbt /app/nhtsa_dbt
COPY cloudrun/job.py /app/job.py
COPY cloudrun/profiles.yml /app/cloudrun/profiles.yml

ENV RUN_AS_ROBOT=1 \
    DBT_PROFILES_DIR=/app/cloudrun \
    PYTHONUNBUFFERED=1 \
    GOOGLE_CLOUD_PROJECT=nhtsa-517016

# Never run as root inside the container
RUN useradd --create-home robot && chown -R robot /app
USER robot

CMD ["python", "job.py"]
