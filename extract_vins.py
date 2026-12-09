import requests, json

url = "https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVINValuesBatch/"

# 1. Read all VINs collected by extract_complaint_vins.py
with open("data/raw/vin_list.json") as f:
    vin_list = json.load(f)
print("VINs to decode:", len(vin_list))

# 2. Decode in chunks of 50 (vPIC's hard limit per call)
all_results = []

for i in range(0, len(vin_list), 50):
    chunk = vin_list[i : i + 50]
    response = requests.post(url, data={"format": "json", "data": ";".join(chunk)}, timeout=60)
    data = response.json()

    # Don't trust HTTP 200 alone: fail fast if this chunk didn't fully decode
    if data["Count"] != len(chunk):
        raise Exception(f"Chunk starting at {i} failed: {data['Message']}")

    all_results.extend(data["Results"])
    print("Decoded", i + len(chunk), "of", len(vin_list))

# 3. Final reconciliation: every VIN in, one row out
if len(all_results) != len(vin_list):
    raise Exception(f"Expected {len(vin_list)} rows, got {len(all_results)}")

# 4. Raw layer: save untouched (same shape as before: Count + Results)
with open("data/raw/vpic_decoded.json", "w") as f:
    json.dump({"Count": len(all_results), "Results": all_results}, f)

print("Saved decoded specs:", len(all_results), "rows")