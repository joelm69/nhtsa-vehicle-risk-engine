"""Cloud Run Job entrypoint: the same steps, in the same order, as the vpic_weekly Airflow DAG.

land_complaints -> load_raw_complaints -> land/load recalls -> land/load NCAP -> land/load new FARS years -> dbt (sample) -> decode_new_vins -> load_raw_vpic
-> dbt build -> export_sheet -> export_complaints_sheet

Runs AS the nhtsa-pipeline service account (RUN_AS_ROBOT=1): no key file, no impersonation.
Cloud Scheduler triggers it weekly. Airflow on the laptop stays the dev/test environment.
"""

import json
import os
import subprocess
import sys
from datetime import datetime, timezone

from include.nhtsa import vpic_pipeline as p

VINS_PER_MODEL_YEAR = int(os.environ.get("VINS_PER_MODEL_YEAR", "5"))
DBT = ["/opt/dbt/bin/dbt"]
DBT_ARGS = [
    "--project-dir", "/app/nhtsa_dbt",
    "--target-path", "/tmp/dbt_target", "--log-path", "/tmp/dbt_logs",
    "--vars", json.dumps({"vins_per_model_year": VINS_PER_MODEL_YEAR}),
]


def dbt(*args):
    print("$ dbt", " ".join(args), flush=True)
    result = subprocess.run(DBT + list(args) + DBT_ARGS)
    if result.returncode != 0:  # a failed test stops the job: bad data never reaches the Sheet
        sys.exit(f"dbt {' '.join(args)} failed")


def main():
    t = datetime.now(timezone.utc)
    prefix = f"ingest_date={t:%Y-%m-%d}/run={t:%H%M%S}"
    print("Run:", prefix, "| vins_per_model_year:", VINS_PER_MODEL_YEAR, flush=True)

    landed = p.land_complaints(prefix)
    p.load_raw_complaints(landed)
    p.load_raw_recalls(p.land_recalls(prefix))
    p.load_raw_ncap(p.land_ncap(prefix))
    for year, file in p.fars_to_load():
        p.load_raw_fars(p.land_fars(prefix, year, file))
    # cautious: only run tests whose parents are ALL selected. Without it, gold's "every gold VIN
    # is in the sample" test runs here against last week's gold, before gold is rebuilt.
    dbt("build", "--select", "stg_complaints", "stg_vin_sample", "stg_vins_to_decode",
        "--indirect-selection", "cautious")
    decoded = p.decode_new_vins(prefix)
    p.load_raw_vpic(decoded)
    dbt("build")
    p.export_gold_to_sheet()
    p.export_complaints_to_sheet()
    print("Done.", flush=True)


if __name__ == "__main__":
    main()
