import json, os

# Build an explicit BigQuery schema for the raw vPIC table: every column is STRING.
# Raw keeps values exactly as the API sent them (e.g. ErrorCode "4,6,14"),
# and staging casts to proper types. Auto-detect turned "4,6,14" into 4614.

with open("data/raw/vpic_decoded.ndjson") as f:
    first_row = json.loads(f.readline())

schema = [{"name": col, "type": "STRING", "mode": "NULLABLE"} for col in first_row]

os.makedirs("schemas", exist_ok=True)
with open("schemas/raw_vpic_decoded.json", "w") as f:
    json.dump(schema, f, indent=2)

print("Wrote schema with", len(schema), "STRING columns")
