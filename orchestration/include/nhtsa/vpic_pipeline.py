"""Week 1 pipeline steps (ELT): NHTSA bulk complaints -> GCS -> BigQuery raw -> dbt picks VINs
-> vPIC decode (only new VINs) -> BigQuery raw -> dbt gold -> Google Sheet.

Python only does what SQL can't: download files and call the vPIC API.
dbt does all selecting, sampling and cleaning (see nhtsa_dbt/models).

Security: no key files. Every GCP call impersonates the least-privilege robot
(nhtsa-pipeline), starting from the read-only ADC file mounted into the container.
"""

import datetime
import gzip
import io
import json
import os
import tempfile
import time
import zipfile

import google.auth
import requests
from google.auth import impersonated_credentials

# ---------------------------------------------------------------- config
PROJECT = "nhtsa-517016"
ROBOT = "nhtsa-pipeline@nhtsa-517016.iam.gserviceaccount.com"
BUCKET = "nhtsa-517016-raw"
LOCATION = "us-central1"
RAW_VPIC = f"{PROJECT}.nhtsa_raw.raw_vpic_decoded"
RAW_COMPLAINTS = f"{PROJECT}.nhtsa_raw.raw_complaints"
RAW_RECALLS = f"{PROJECT}.nhtsa_raw.raw_recalls"
RAW_NCAP = f"{PROJECT}.nhtsa_raw.raw_ncap"
RAW_FARS = f"{PROJECT}.nhtsa_raw.raw_fars_{{file}}_{{year}}"  # one table per crash year: columns change between years
VINS_TO_DECODE = f"{PROJECT}.nhtsa_staging.stg_vins_to_decode"
GOLD_TABLE = f"{PROJECT}.nhtsa_gold.gold_vehicles_tableau"  # specs + BigQuery ML segment
SHEET_ID = "1Mw_dGuHqZNFEBbauBVPnybDsWBvGBp18llUKrmrktyI"
SHEET_TAB = "Nhtsa_Gold_Vehicle_Specs_Sheet"
COMPLAINTS_SHEET_ID = "1agozchwJ4zH5N1aWm7e0RsDSGt3LJcxHOuqDcHfX0JA"  # "NHTSA Complaints Alerts"

VPIC_BATCH_LIMIT = 50  # vPIC fails above 50 VINs per call (and still returns HTTP 200)

# NHTSA bulk complaint files, split by date received. 2015+ covers model years 2017-2026.
COMPLAINT_URL = "https://static.nhtsa.gov/odi/ffdd/cmpl/{name}.zip"


def complaint_files(year=None, exists=None):
    """NHTSA names the files in 5-year blocks from 2015 (2015-2019, 2020-2024) and the newest
    block by the current year (2025-2026, renamed 2025-2027 once 2027 data arrives).
    In early January the rename may not have happened yet, so fall back to last year's name;
    a block that exists under neither name is not published yet and is skipped."""
    year = year or datetime.datetime.now(datetime.timezone.utc).year
    exists = exists or (lambda name: requests.head(COMPLAINT_URL.format(name=name), timeout=30).status_code == 200)
    names = []
    for start in range(2015, year + 1, 5):
        end = min(start + 4, year)
        for candidate in dict.fromkeys([end, end - 1]):  # this year's name, then last year's
            name = f"COMPLAINTS_RECEIVED_{start}-{candidate}"
            if candidate >= start and exists(name):
                names.append(name)
                break
    return names
# The 51 tab-separated fields, in order, from NHTSA's CMPL.txt field guide
CMPL_FIELDS = [
    "CMPLID", "ODINO", "MFR_NAME", "MAKETXT", "MODELTXT", "YEARTXT", "CRASH", "FAILDATE",
    "FIRE", "INJURED", "DEATHS", "COMPDESC", "CITY", "STATE", "VIN", "DATEA", "LDATE", "MILES",
    "OCCURENCES", "CDESCR", "CMPL_TYPE", "POLICE_RPT_YN", "PURCH_DT", "ORIG_OWNER_YN",
    "ANTI_BRAKES_YN", "CRUISE_CONT_YN", "NUM_CYLS", "DRIVE_TRAIN", "FUEL_SYS", "FUEL_TYPE",
    "TRANS_TYPE", "VEH_SPEED", "DOT", "TIRE_SIZE", "LOC_OF_TIRE", "TIRE_FAIL_TYPE",
    "ORIG_EQUIP_YN", "MANUF_DT", "SEAT_TYPE", "RESTRAINT_TYPE", "DEALER_NAME", "DEALER_TEL",
    "DEALER_CITY", "DEALER_STATE", "DEALER_ZIP", "PROD_TYPE", "REPAIRED_YN", "MEDICAL_ATTN",
    "VEHICLES_TOWED_YN", "STATE_OF_INCIDENT", "VEHICLE_OPERATOR",
]

# NHTSA recall file for campaigns from 2010 on (model years 2017-2026 are all in it)
RECALL_URL = "https://static.nhtsa.gov/odi/ffdd/rcl/{name}.zip"
RECALL_FILES = ["FLAT_RCL_POST_2010"]
# The 29 tab-separated fields, in order, from NHTSA's RCL.txt field guide
RCL_FIELDS = [
    "RECORD_ID", "CAMPNO", "MAKETXT", "MODELTXT", "YEARTXT", "MFGCAMPNO", "COMPNAME", "MFGNAME",
    "BGMAN", "ENDMAN", "RCLTYPECD", "POTAFF", "ODATE", "INFLUENCED_BY", "MFGTXT", "RCDATE",
    "DATEA", "RPNO", "FMVSS", "DESC_DEFECT", "CONEQUENCE_DEFECT", "CORRECTIVE_ACTION", "NOTES",
    "RCL_CMPT_ID", "MFR_COMP_NAME", "MFR_COMP_DESC", "MFR_COMP_PTNO", "DO_NOT_DRIVE",
    "PARK_OUTSIDE",
]

# NHTSA crash-test (NCAP) ratings, every rated vehicle since 1990: one plain CSV with a header row
NCAP_URL = "https://static.nhtsa.gov/nhtsa/downloads/Safercar/Safercar_data.csv"

# FARS: every fatal crash on US public roads, from police reports. One national zip per crash year,
# published about a year after the year ends.
FARS_URL = "https://static.nhtsa.gov/nhtsa/downloads/FARS/{year}/National/FARS{year}NationalCSV.zip"
FARS_FILES = ("accident", "vehicle", "person")  # one row per crash / vehicle / person involved
FARS_FIRST_YEAR = 2017  # same start as the complaints window (model years 2017+)

CLOUD = "https://www.googleapis.com/auth/cloud-platform"
SHEETS = "https://www.googleapis.com/auth/spreadsheets"


# ---------------------------------------------------------------- helpers
def robot_credentials(scopes):
    """Credentials that act as the robot (nhtsa-pipeline), never a key file.
    - Cloud Run (RUN_AS_ROBOT=1): the job already IS the robot, so use its own identity.
    - Local Airflow: mint a short-lived robot token from the mounted ADC (impersonation)."""
    if os.environ.get("RUN_AS_ROBOT") == "1":
        creds, _ = google.auth.default(scopes=scopes)
        return creds
    source, _ = google.auth.default(scopes=[CLOUD])
    return impersonated_credentials.Credentials(
        source_credentials=source, target_principal=ROBOT, target_scopes=scopes, lifetime=3600
    )


def _bucket():
    from google.cloud import storage
    return storage.Client(project=PROJECT, credentials=robot_credentials([CLOUD])).bucket(BUCKET)


def _bq():
    from google.cloud import bigquery
    return bigquery.Client(project=PROJECT, credentials=robot_credentials([CLOUD]), location=LOCATION)


def _create_once(blob, upload):
    """Raw is immutable: the robot can create but not overwrite/delete objects.
    if_generation_match=0 = "create only": a retried upload that already landed gets 412
    instead of attempting an overwrite (which would need storage.objects.delete)."""
    from google.api_core.exceptions import PreconditionFailed
    try:
        upload(if_generation_match=0)
    except PreconditionFailed:
        print(f"exists, keeping original: gs://{BUCKET}/{blob.name}")


def _write_text_once(path, text):
    blob = _bucket().blob(path)
    _create_once(blob, lambda **kw: blob.upload_from_string(text, content_type="application/json", **kw))


def _write_file_once(path, local_path, content_type):
    blob = _bucket().blob(path)
    # Large files: resumable upload in 8 MB chunks, each with its own timeout. One big request
    # timed out after 120 s on a home connection; a slow chunk now just gets retried.
    # The library's default retry gives up after 120 s in total, too short for a flaky home
    # uplink: allow up to 30 min of chunk retries before failing the task.
    from google.cloud.storage.retry import DEFAULT_RETRY
    blob.chunk_size = 8 * 1024 * 1024
    _create_once(blob, lambda **kw: blob.upload_from_filename(
        local_path, content_type=content_type, timeout=600,
        retry=DEFAULT_RETRY.with_timeout(1800), **kw))


def _download_zip(url, dest, tries=5):
    """NHTSA's file server sometimes cuts large downloads short (e.g. at 10 MiB) and does not
    support resuming. So: download fresh each attempt and only accept a zip that opens cleanly."""
    for attempt in range(1, tries + 1):
        with requests.get(url, stream=True, timeout=300) as r:
            r.raise_for_status()
            with open(dest, "wb") as f:
                for block in r.iter_content(1 << 20):
                    f.write(block)
        try:
            with zipfile.ZipFile(dest) as z:
                if z.testzip() is None:
                    return
        except zipfile.BadZipFile:
            pass
        print(f"{url}: attempt {attempt} incomplete ({os.path.getsize(dest)} bytes), retrying fresh")
        time.sleep(10 * attempt)
    raise ValueError(f"{url}: no complete download after {tries} attempts")


# ---------------------------------------------------------------- tasks
def land_complaints(run_prefix):
    return _land_bulk(COMPLAINT_URL, complaint_files(), f"complaints_bulk/{run_prefix}", "complaint")


def land_recalls(run_prefix):
    return _land_bulk(RECALL_URL, RECALL_FILES, f"recalls_bulk/{run_prefix}", "recall")


def _land_bulk(url, names, folder, label):
    """Extract + Load step 1: land each bulk file in GCS, untouched in content. NHTSA ships zip;
    BigQuery reads gzip, not zip, so we re-compress the identical text as .txt.gz (lossless,
    same bytes inside) and store only that: half the upload of keeping both.
    Returns the .gz URIs and the total line count, used to reconcile the BigQuery load."""
    uris, lines = [], 0
    with tempfile.TemporaryDirectory() as tmp:
        for name in names:
            zip_path = os.path.join(tmp, f"{name}.zip")
            _download_zip(url.format(name=name), zip_path)

            gz_path = os.path.join(tmp, f"{name}.txt.gz")
            n = 0
            with zipfile.ZipFile(zip_path) as z, z.open(f"{name}.txt") as src, gzip.open(gz_path, "wb") as dst:
                for line in src:
                    dst.write(line)
                    n += 1
            gz_name = f"{folder}/{name}.txt.gz"
            _write_file_once(gz_name, gz_path, "application/gzip")
            uris.append(f"gs://{BUCKET}/{gz_name}")
            lines += n
            print(f"{name}: {n} {label} rows landed")
            os.remove(zip_path)
            os.remove(gz_path)
    print(f"Total {label} rows:", lines)
    return {"uris": uris, "rows": lines}


def land_ncap(run_prefix):
    """Extract + Load step 1 for crash-test ratings: land NHTSA's NCAP CSV in GCS as .csv.gz.
    Rows are counted with a CSV parser, not by lines: footnote fields contain line breaks.
    Returns the URI, the row count (to reconcile the load) and the header (the raw columns)."""
    import csv

    r = requests.get(NCAP_URL, timeout=300)
    r.raise_for_status()
    if "Content-Length" in r.headers and "Content-Encoding" not in r.headers \
            and len(r.content) != int(r.headers["Content-Length"]):
        raise ValueError(f"NCAP download cut short: {len(r.content)} of {r.headers['Content-Length']} bytes")
    text = r.content.decode("utf-8")
    records = list(csv.reader(io.StringIO(text, newline="")))
    header, rows = records[0], records[1:]
    bad = [i for i, row in enumerate(rows, start=2) if len(row) != len(header)]
    if bad:  # a cut-off last record or a format change: stop before anything lands
        raise ValueError(f"NCAP rows with the wrong number of fields (first at line {bad[0]})")

    path = f"ncap_bulk/{run_prefix}/Safercar_data.csv.gz"
    with tempfile.TemporaryDirectory() as tmp:
        gz_path = os.path.join(tmp, "Safercar_data.csv.gz")
        with gzip.open(gz_path, "wb") as f:
            f.write(r.content)  # identical bytes inside the gzip
        _write_file_once(path, gz_path, "application/gzip")
    print(f"NCAP: {len(rows)} rows, {len(header)} columns landed")
    return {"uris": [f"gs://{BUCKET}/{path}"], "rows": len(rows), "fields": header}


def load_raw_ncap(landed):
    """Comma-separated with quotes and a header row, unlike the tab files: override those options."""
    return _load_raw(landed, RAW_NCAP, landed["fields"], field_delimiter=",", quote_character='"',
                     skip_leading_rows=1, allow_quoted_newlines=True)


def fars_to_load(year=None, loaded=None, exists=None):
    """(crash year, file) pairs NHTSA has published that have no raw table yet. Most weeks: one HEAD request, nothing to do.
    shortcut: a year is loaded once, so NHTSA's later revision of that year is not picked up; drop its raw tables to reload."""
    year = year or datetime.datetime.now(datetime.timezone.utc).year
    if loaded is None:
        loaded = {t.table_id for t in _bq().list_tables(f"{PROJECT}.nhtsa_raw")}
    exists = exists or (lambda y: requests.head(FARS_URL.format(year=y), timeout=30).status_code == 200)
    missing = {y: [f for f in FARS_FILES if f"raw_fars_{f}_{y}" not in loaded] for y in range(FARS_FIRST_YEAR, year)}
    return [(y, f) for y, files in missing.items() if files and exists(y) for f in files]


def land_fars(run_prefix, year, file):
    """Extract + Load step 1 for fatal crashes: land one of the year's FARS_FILES in GCS as .csv.gz.
    The file sits at the zip root in older years and in a folder later, and its case changes: match the name only."""
    import csv

    with tempfile.TemporaryDirectory() as tmp:
        zip_path = os.path.join(tmp, "fars.zip")
        _download_zip(FARS_URL.format(year=year), zip_path)
        with zipfile.ZipFile(zip_path) as z:
            (name,) = [n for n in z.namelist() if n.rsplit("/", 1)[-1].lower() == f"{file}.csv"]
            data = z.read(name)
        try:
            text = data.decode("utf-8-sig")  # some years start with a byte-order mark: keep it out of the first column name
        except UnicodeDecodeError:  # some files are Windows-1252 (city names like LA CAÑADA): same text, re-encoded as UTF-8 for BigQuery
            text = data.decode("cp1252")
            data = text.encode("utf-8")
        records = csv.reader(io.StringIO(text, newline=""))
        header, rows = next(records), 0
        for rows, row in enumerate(records, start=1):  # one row at a time: vehicle and person are 100 MB+ with 100-200 columns
            if len(row) != len(header):  # a cut-off record or a format change: stop before anything lands
                raise ValueError(f"FARS {year} {file}: wrong number of fields in data row {rows}")

        path = f"fars_bulk/{run_prefix}/FARS{year}_{file}.csv.gz"
        gz_path = os.path.join(tmp, "fars.csv.gz")
        with gzip.open(gz_path, "wb") as f:
            f.write(data)  # identical bytes inside the gzip
        _write_file_once(path, gz_path, "application/gzip")
    print(f"FARS {year} {file}: {rows} rows, {len(header)} columns landed")
    return {"uris": [f"gs://{BUCKET}/{path}"], "rows": rows, "fields": header, "year": year, "file": file}


def load_raw_fars(landed):
    """Each year gets its own header as its schema; staging reads raw_fars_<file>_* (matched by column name)."""
    return _load_raw(landed, RAW_FARS.format(file=landed["file"], year=landed["year"]), landed["fields"], field_delimiter=",",
                     quote_character='"', skip_leading_rows=1, allow_quoted_newlines=True)


def load_raw_complaints(landed):
    return _load_raw(landed, RAW_COMPLAINTS, CMPL_FIELDS)


def load_raw_recalls(landed):
    return _load_raw(landed, RAW_RECALLS, RCL_FIELDS)


def _load_raw(landed, table, fields, **csv_options):
    """Load every landed file into a raw table as all-STRING columns (no type guessing),
    replacing the previous snapshot. GCS keeps every week's files, so raw history is never lost.
    Defaults fit NHTSA's tab files; csv_options overrides them (e.g. the NCAP CSV)."""
    from google.cloud import bigquery

    # narratives contain quotes: in the tab files, treat them as plain text
    options = {"field_delimiter": "\t", "quote_character": ""} | csv_options

    client = _bq()
    job = client.load_table_from_uri(
        landed["uris"],
        table,
        job_config=bigquery.LoadJobConfig(
            source_format=bigquery.SourceFormat.CSV,
            schema=[bigquery.SchemaField(f, "STRING") for f in fields],
            write_disposition=bigquery.WriteDisposition.WRITE_TRUNCATE,
            encoding="UTF-8",
            **options,
        ),
    )
    job.result()
    loaded = client.get_table(table).num_rows
    if loaded != landed["rows"]:  # reconcile: lines landed = rows loaded
        raise ValueError(f"{table} has {loaded} rows, files had {landed['rows']}")
    print(table, "rows:", loaded)
    return loaded


def decode_new_vins(run_prefix):
    """Decode only the VINs dbt picked that we have never decoded (stg_vins_to_decode).
    A VIN's specs never change, so each VIN is decoded once: the first run is long,
    weekly runs only handle new VINs."""
    vins = [row.vin for row in _bq().query(f"select vin from `{VINS_TO_DECODE}` order by vin").result()]
    print("VINs to decode:", len(vins))
    if not vins:
        return {"path": None, "rows": 0}

    url = "https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVINValuesBatch/"
    rows = []
    for i in range(0, len(vins), VPIC_BATCH_LIMIT):
        chunk = vins[i : i + VPIC_BATCH_LIMIT]
        # vPIC is a free public API: it drops connections if we fire batches back to back.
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
        if data["Count"] != len(chunk):  # HTTP 200 is not proof of success
            raise ValueError(f"Chunk at {i} decoded {data['Count']}/{len(chunk)}: {data['Message']}")
        rows.extend(data["Results"])
        if (i // VPIC_BATCH_LIMIT) % 20 == 0:
            print(f"decoded {len(rows)} of {len(vins)}")
        time.sleep(2)

    path = f"vpic/{run_prefix}/vpic_decoded.ndjson"
    _write_text_once(path, "\n".join(json.dumps(row) for row in rows))
    print("Decoded rows:", len(rows))
    return {"path": path, "rows": len(rows)}


def load_raw_vpic(decoded):
    """APPEND this run's decodes to raw (raw accumulates every VIN ever decoded).
    All-STRING schema, taken from the existing table: auto-detect once turned "4,6,14" into 4614."""
    from google.cloud import bigquery

    if not decoded["rows"]:
        print("Nothing new to load")
        return 0
    client = _bq()
    before = client.get_table(RAW_VPIC).num_rows
    job = client.load_table_from_uri(
        f"gs://{BUCKET}/{decoded['path']}",
        RAW_VPIC,
        job_config=bigquery.LoadJobConfig(
            source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
            schema=client.get_table(RAW_VPIC).schema,
            ignore_unknown_values=True,  # if vPIC ever adds a field, don't fail the load
            write_disposition=bigquery.WriteDisposition.WRITE_APPEND,
        ),
    )
    job.result()
    added = client.get_table(RAW_VPIC).num_rows - before
    if added != decoded["rows"]:  # reconcile: decoded rows in = rows appended
        raise ValueError(f"Appended {added} rows, decode produced {decoded['rows']}")
    print(f"Raw vPIC rows appended: {added} (table now {before + added})")
    return added


SHEET_BUDGET_MB = 9  # Tableau Public can't use a Google Sheet over ~10 MB: keep 1 MB of headroom


def export_table_to_sheet(table, sheet_id, tab_name, order_by, budget_mb=SHEET_BUDGET_MB):
    """Overwrite one Sheet tab with a BigQuery table. Use this for EVERY Sheet in the project.

    Size guard: measures the data as CSV text and refuses to write if it exceeds the budget,
    BEFORE clearing the tab, so the dashboard keeps last week's good data instead of breaking.
    Fix an over-budget table upstream: aggregate in gold, drop wide columns, or split it
    across workbooks/Sheets. Never raise the budget to make the error go away.
    Writes in chunks: one giant request can exceed the Sheets API payload limit."""
    import csv
    import io

    import gspread

    result = _bq().query(f"select * from `{table}` order by {order_by}").result()
    header = [f.name for f in result.schema]
    # Dates as ISO text (2026-12-01): the Sheets API can't send date objects
    rows = [["" if v is None else v.isoformat() if isinstance(v, datetime.date) else v
             for v in row.values()] for row in result]

    buf = io.StringIO()
    csv.writer(buf).writerows([header] + rows)
    size_mb = len(buf.getvalue().encode("utf-8")) / (1024 * 1024)
    print(f"{table}: {len(rows)} rows, {size_mb:.2f} MB as CSV (budget {budget_mb} MB)")
    if size_mb > budget_mb:
        raise ValueError(
            f"{table} is {size_mb:.2f} MB, over the {budget_mb} MB Tableau Public budget. "
            "Sheet left untouched. Aggregate or split it in dbt before exporting."
        )

    # BackOff: retries rate limits (429) and timeouts (408) with growing waits, so one blip
    # doesn't leave the tab cleared and half written. shortcut: 5xx errors still fail the run.
    tab = (gspread.authorize(robot_credentials([SHEETS]), http_client=gspread.BackOffHTTPClient)
           .open_by_key(sheet_id).worksheet(tab_name))
    tab.clear()
    if tab.row_count < len(rows) + 1:
        tab.add_rows(len(rows) + 1 - tab.row_count)
    tab.update([header], "A1", value_input_option="RAW")
    for start in range(0, len(rows), 5000):
        tab.update(rows[start : start + 5000], f"A{start + 2}", value_input_option="RAW")  # RAW: "4,6,14" stays text
    print(f"Sheet rows written: {len(rows)} (+1 header)")
    return {"rows": len(rows), "mb": round(size_mb, 2)}


def export_gold_to_sheet():
    """Week 1 export: gold vehicle specs to the Sheet Tableau Public reads from."""
    return export_table_to_sheet(GOLD_TABLE, SHEET_ID, SHEET_TAB, "make, model, model_year, vin")


def export_complaints_to_sheet():
    """Complaints dashboard: the alerts, how they line up with recalls, severity by powertrain, NCAP stars, FARS deaths by state, FARS hotspots, the FARS collision matrix, the vehicle risk rating and the vehicle problem score and parts, one tab each."""
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_alerts_tableau", COMPLAINTS_SHEET_ID,
                          "alerts_monthly", "make, model, received_month")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_alerts_vs_recalls", COMPLAINTS_SHEET_ID,
                          "alerts_vs_recalls", "make, model, received_month")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_severity_by_powertrain", COMPLAINTS_SHEET_ID,
                          "severity_by_powertrain", "powertrain, model_year, make")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_ncap_vs_complaints", COMPLAINTS_SHEET_ID,
                          "ncap_vs_complaints", "make, model, model_year")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_fars_state_year", COMPLAINTS_SHEET_ID,
                          "fars_state_year", "state_name, crash_year")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_fars_hotspots", COMPLAINTS_SHEET_ID,
                          "fars_hotspots", "crashes desc, hotspot_id")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_fars_collision_matrix", COMPLAINTS_SHEET_ID,
                          "fars_collision_matrix", "vehicle_type, other_vehicle_type, crash_year")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_vehicle_risk_rating", COMPLAINTS_SHEET_ID,
                          "vehicle_risk_rating", "make, model, model_year")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_vehicle_problem_score", COMPLAINTS_SHEET_ID,
                          "vehicle_problem_score", "vehicle_type, fewest_place")
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_vehicle_problem_parts", COMPLAINTS_SHEET_ID,
                          "vehicle_problem_parts", "make, model, part_group")
    # Every number quoted on the portfolio page; the page reads this tab as a published CSV
    export_table_to_sheet(f"{PROJECT}.nhtsa_gold.gold_page_stats", COMPLAINTS_SHEET_ID,
                          "page_stats", "stat_key")
