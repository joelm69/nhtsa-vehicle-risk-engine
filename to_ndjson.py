import json

# 1. Read the raw batch response
with open("data/raw/vpic_decoded.json") as f:
    data = json.load(f)                                  # blank 1

# 2. Write one VIN per line
with open("data/raw/vpic_decoded.ndjson", "w") as f:
    for row in data["Results"]:                          # blank 2
        f.write(json.dumps(row) + "\n")                  # blank 3

print("Wrote", len(data["Results"]), "rows")
