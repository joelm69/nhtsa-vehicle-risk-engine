import requests, json, os, random
random.seed(42)

# --- Rolling window settings: change LATEST_MODEL_YEAR when new data arrives ---
LATEST_MODEL_YEAR = 2026
WINDOW = 10
years = range(LATEST_MODEL_YEAR - WINDOW + 1, LATEST_MODEL_YEAR + 1)  # the last WINDOW model years

vehicles = [
    ("tesla",   "model 3",        ["model 3", "model 3 (all variants)", "model 3 early release"]),
    ("toyota",  "camry",          ["camry", "camry hybrid"]),
    ("ford",    "mustang mach-e", ["mustang mach-e"]),
    ("ford",    "escape",         ["escape", "escape gas", "escape hev", "escape phev"]),
    ("hyundai", "ioniq 5",        ["ioniq 5"]),
    ("hyundai", "tucson",         ["tucson", "tucson hybrid", "tucson plug-in hybrid"]),
]
all_vins = []
os.makedirs("data/raw/complaints", exist_ok=True)

for year in years:
    for make, model, variants in vehicles:
        vins = set()
        for name in variants:                       # try every NHTSA name for this car
            url = "https://api.nhtsa.gov/complaints/complaintsByVehicle"
            response = requests.get(url, params={"make": make, "model": name, "modelYear": year}, timeout=60)
            data = response.json()

            # Raw layer: one untouched file per exact NHTSA name
            with open(f"data/raw/complaints/{make}_{name.replace(' ', '_')}_{year}.json", "w") as f:
                json.dump(data, f)

            vins |= set(r["vin"].strip().upper() for r in data["results"] if r.get("vin"))

        if len(vins) == 0:
            print(f"WARNING {make} {model} {year} -> 0 VINs (didn't exist, or a name we don't know)")
            continue

        picked = random.sample(sorted(vins), min(8, len(vins)))  # 8, or fewer if there aren't 8
        print(make, model, year, "->", len(vins), "unique VINs, picked", len(picked))
        all_vins.extend(picked)

print("Total VINs:", len(all_vins))

with open("data/raw/vin_list.json", "w") as f:
    json.dump(all_vins, f)
print("Saved VIN list")