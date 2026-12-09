"""Week 1 pipeline steps: complaints VIN sample -> vPIC decode -> GCS -> BigQuery raw -> Google Sheet.

Production version of the hand-run scripts in the repo root (extract_complaint_vins.py,
extract_vins.py, to_ndjson.py, make_schema.py). Each function is one Airflow task.

Security: no key files. Every GCP call impersonates the least-privilege robot
(nhtsa-pipeline), starting from the read-only ADC file mounted into the container.
"""

import json
import random
import time

import google.auth
import requests
from google.auth import impersonated_credentials

# ---------------------------------------------------------------- config
PROJECT = "nhtsa-517016"
ROBOT = "nhtsa-pipeline@nhtsa-517016.iam.gserviceaccount.com"
BUCKET = "nhtsa-517016-raw"
RAW_TABLE = f"{PROJECT}.nhtsa_raw.raw_vpic_decoded"
GOLD_TABLE = f"{PROJECT}.nhtsa_gold.gold_vehicle_specs"
LOCATION = "us-central1"
SHEET_ID = "1Mw_dGuHqZNFEBbauBVPnybDsWBvGBp18llUKrmrktyI"
SHEET_TAB = "Nhtsa_Gold_Vehicle_Specs_Sheet"

LATEST_MODEL_YEAR = 2026  # keep in step with dbt var latest_model_year
WINDOW = 10               # keep in step with dbt var window_years
VPIC_BATCH_LIMIT = 50     # vPIC fails above 50 VINs per call (and still returns HTTP 200)

# (make, model, every name NHTSA has used for it across years)
VEHICLES = [
    ("tesla",   "model 3",        ["model 3", "model 3 (all variants)", "model 3 early release"]),
    ("toyota",  "camry",          ["camry", "camry hybrid"]),
    ("ford",    "mustang mach-e", ["mustang mach-e"]),
    ("ford",    "escape",         ["escape", "escape gas", "escape hev", "escape phev"]),
    ("hyundai", "ioniq 5",        ["ioniq 5"]),
    ("hyundai", "tucson",         ["tucson", "tucson hybrid", "tucson plug-in hybrid"]),
]

CLOUD = "https://www.googleapis.com/auth/cloud-platform"
SHEETS = "https://www.googleapis.com/auth/spreadsheets"


# ---------------------------------------------------------------- helpers
def robot_credentials(scopes):
    """Short-lived token for the robot, minted from the mounted ADC (no key file)."""
    source, _ = google.auth.default(scopes=[CLOUD])
    return impersonated_credentials.Credentials(
        source_credentials=source, target_principal=ROBOT, target_scopes=scopes, lifetime=3600
    )


def _bucket():
    from google.cloud import storage
    return storage.Client(project=PROJECT, credentials=robot_credentials([CLOUD])).bucket(BUCKET)


def _write_once(path, text):
    """Raw is immutable: the robot can create but not overwrite/delete.
    On a task retry the object may already exist, so first write wins (idempotent)."""
    from google.api_core.exceptions import PreconditionFailed

    blob = _bucket().blob(path)
    try:
        # if_generation_match=0 = "create only". If the client auto-retries an upload that
        # actually succeeded, GCS answers 412 instead of attempting an overwrite (which would
        # need storage.objects.delete, a permission the robot deliberately does not have).
        blob.upload_from_string(text, content_type="application/json", if_generation_match=0)
    except PreconditionFailed:
        print(f"exists, keeping original: gs://{BUCKET}/{path}")


def _get_json(url, params, tries=3):
    for attempt in range(1, tries + 1):
        try:
            r = requests.get(url, params=params, timeout=60)
            # The complaints API answers HTTP 400 for a model name that didn't exist that year,
            # but the body is a normal empty result: {"count":0,"results":[]}. Judge by the body.
            if r.status_code == 400:
                body = r.json()
                if "results" in body:
                    return body
            r.raise_for_status()
            return r.json()
        except (requests.RequestException, ValueError):
            if attempt == tries:
                raise
            time.sleep(5 * attempt)


# ---------------------------------------------------------------- tasks
def sample_complaint_vins(run_prefix, vins_per_car):
    """Pull complaints per car-year (all name aliases), land each response in GCS,
    and randomly sample up to `vins_per_car` unique partial VINs. Returns the VIN list path."""
    random.seed(42)  # reproducible sample
    years = range(LATEST_MODEL_YEAR - WINDOW + 1, LATEST_MODEL_YEAR + 1)
    url = "https://api.nhtsa.gov/complaints/complaintsByVehicle"
    all_vins = []

    for year in years:
        for make, model, variants in VEHICLES:
            vins = set()
            for name in variants:
                data = _get_json(url, {"make": make, "model": name, "modelYear": year})
                _write_once(
                    f"complaints/{run_prefix}/{make}_{name.replace(' ', '_')}_{year}.json",
                    json.dumps(data),
                )
                vins |= {r["vin"].strip().upper() for r in data.get("results", []) if r.get("vin")}
            if not vins:
                print(f"WARNING {make} {model} {year}: 0 VINs (source gap or unknown name)")
                continue
            picked = random.sample(sorted(vins), min(vins_per_car, len(vins)))
            print(f"{make} {model} {year}: {len(vins)} unique, picked {len(picked)}")
            all_vins.extend(picked)

    all_vins = sorted(set(all_vins))
    if not all_vins:
        raise ValueError("No VINs sampled: the complaints API returned nothing")
    path = f"vin_lists/{run_prefix}/vin_list.json"
    _write_once(path, json.dumps(all_vins))
    print("Total VINs:", len(all_vins))
    return path


def decode_vins(run_prefix, vin_list_path):
    """Batch-decode in chunks of 50; fail fast on partial decodes. Writes NDJSON to GCS."""
    vins = json.loads(_bucket().blob(vin_list_path).download_as_text())
    url = "https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVINValuesBatch/"
    rows = []

    for i in range(0, len(vins), VPIC_BATCH_LIMIT):
        chunk = vins[i : i + VPIC_BATCH_LIMIT]
        # vPIC is a free public API: it drops connections if we fire 50+ batches back to back.
        # Retry just this chunk with growing waits, and pause between chunks to stay polite.
        for attempt in range(1, 6):
            try:
                r = requests.post(url, data={"format": "json", "data": ";".join(chunk)}, timeout=120)
                r.raise_for_status()
                data = r.json()
                break
            except (requests.RequestException, ValueError) as e:
                if attempt == 5:
                    raise
                print(f"chunk at {i}: attempt {attempt} failed ({type(e).__name__}), retrying")
                time.sleep(10 * attempt)
        time.sleep(2)
        if data["Count"] != len(chunk):  # HTTP 200 is not proof of success
            raise ValueError(f"Chunk at {i} decoded {data['Count']}/{len(chunk)}: {data['Message']}")
        rows.extend(data["Results"])

    if len(rows) != len(vins):
        raise ValueError(f"Expected {len(vins)} rows, got {len(rows)}")

    path = f"vpic/{run_prefix}/vpic_decoded.ndjson"
    _write_once(path, "\n".join(json.dumps(row) for row in rows))
    print("Decoded rows:", len(rows))
    return {"path": path, "rows": len(rows)}


def load_raw(decoded):
    """Load this run's NDJSON into raw with an explicit all-STRING schema
    (auto-detect once turned ErrorCode "4,6,14" into 4614). GCS keeps every run's file."""
    from google.cloud import bigquery

    first = json.loads(_bucket().blob(decoded["path"]).download_as_text().split("\n", 1)[0])
    schema = [bigquery.SchemaField(name, "STRING") for name in first]

    client = bigquery.Client(project=PROJECT, credentials=robot_credentials([CLOUD]), location=LOCATION)
    job = client.load_table_from_uri(
        f"gs://{BUCKET}/{decoded['path']}",
        RAW_TABLE,
        job_config=bigquery.LoadJobConfig(
            source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
            schema=schema,
            write_disposition=bigquery.WriteDisposition.WRITE_TRUNCATE,
        ),
    )
    job.result()
    loaded = client.get_table(RAW_TABLE).num_rows
    if loaded != decoded["rows"]:  # reconcile: decoded rows in = raw rows out
        raise ValueError(f"Raw has {loaded} rows, decode produced {decoded['rows']}")
    print("Raw rows:", loaded)
    return loaded


def export_gold_to_sheet():
    """Overwrite the Sheet tab Tableau Public reads from. Same Sheet + tab = Tableau stays connected."""
    import gspread
    from google.cloud import bigquery

    client = bigquery.Client(project=PROJECT, credentials=robot_credentials([CLOUD]), location=LOCATION)
    result = client.query(f"select * from `{GOLD_TABLE}` order by make, model, model_year, vin").result()
    header = [f.name for f in result.schema]
    rows = [["" if v is None else v for v in row.values()] for row in result]

    tab = gspread.authorize(robot_credentials([SHEETS])).open_by_key(SHEET_ID).worksheet(SHEET_TAB)
    tab.clear()
    tab.update([header] + rows, value_input_option="RAW")  # RAW: "4,6,14" stays text
    print(f"Sheet rows written: {len(rows)} (+1 header)")
    return len(rows)
