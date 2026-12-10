"""One-off: fill plant coordinates for the dbt seed nhtsa_dbt/seeds/plant_locations.csv.

Input: a CSV of every raw plant location in gold, exported with:
  select distinct v.plant_country raw_country, coalesce(v.plant_state,'') raw_state,
         v.plant_city raw_city, g.plant_country clean_country,
         coalesce(g.plant_state,'') clean_state, g.plant_city clean_city
  from nhtsa_gold.gold_vehicle_specs g join nhtsa_staging.stg_vpic_vehicles v using (vin)
  where v.plant_city is not null

Hand-curated rows (source=hand) are kept as they are. Every other plant is looked up with
OpenStreetMap Nominatim (source=geocoded): free, no key, policy = max 1 request/second,
identify the app, cache results. Coordinates are city centroids: fine for a plant map,
not exact factory gates. Review the CSV diff before committing, like any code change.

Usage: python scripts/geocode_plants.py <plants_export.csv> [cache.json]
"""

import csv
import json
import os
import sys
import time

import requests

SEED = os.path.join(os.path.dirname(__file__), "..", "nhtsa_dbt", "seeds", "plant_locations.csv")
FIELDS = ["raw_country", "raw_state", "raw_city", "plant_city", "plant_state", "latitude", "longitude", "source"]
HEADERS = {"User-Agent": "nhtsa-portfolio-plant-geocoder/1.0"}  # generic app id, no personal details


def lookup(city, state, country, cache):
    key = f"{city}|{state}|{country}"
    if key in cache:
        return cache[key]
    attempts = []
    if state:
        attempts.append({"city": city, "state": state, "country": country})
    attempts.append({"city": city, "country": country})
    attempts.append({"q": f"{city}, {country}"})
    result = None
    for params in attempts:
        for attempt in range(1, 4):  # a slow public server: retry timeouts, gently
            time.sleep(1.1 * attempt)  # Nominatim usage policy: at most 1 request per second
            try:
                r = requests.get("https://nominatim.openstreetmap.org/search",
                                 params={**params, "format": "json", "limit": 1}, headers=HEADERS, timeout=60)
                r.raise_for_status()
                hits = r.json()
                break
            except requests.RequestException:
                if attempt == 3:
                    raise
        if hits:
            result = [round(float(hits[0]["lat"]), 4), round(float(hits[0]["lon"]), 4)]
            break
    cache[key] = result
    return result


def main(export_path, cache_path="geocode_cache.json"):
    cache = json.load(open(cache_path)) if os.path.exists(cache_path) else {}

    # existing seed: hand rows win. Old seed had no raw_state, so fill it in from the export.
    with open(SEED) as f:
        old = list(csv.DictReader(f))
    hand = {(r["raw_country"], r["raw_city"]): r for r in old if r.get("source", "hand") == "hand"}

    rows, missing = {}, []
    with open(export_path) as f:
        plants = list(csv.DictReader(f))
    for p in plants:
        key = (p["raw_country"], p["raw_state"], p["raw_city"])
        h = hand.get((p["raw_country"], p["raw_city"]))
        if h:
            rows[key] = {**{k: h[k] for k in ["plant_city", "plant_state", "latitude", "longitude"]},
                         "raw_country": p["raw_country"], "raw_state": p["raw_state"],
                         "raw_city": p["raw_city"], "source": "hand"}
            continue
        coords = lookup(p["clean_city"], p["clean_state"], p["clean_country"], cache)
        json.dump(cache, open(cache_path, "w"))
        if not coords:
            missing.append(key)
            continue
        rows[key] = {"raw_country": p["raw_country"], "raw_state": p["raw_state"], "raw_city": p["raw_city"],
                     "plant_city": p["clean_city"], "plant_state": p["clean_state"],
                     "latitude": coords[0], "longitude": coords[1], "source": "geocoded"}
        print(f"{p['clean_city']}, {p['clean_state'] or '-'}, {p['clean_country']}: {coords}", flush=True)

    with open(SEED, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        for key in sorted(rows):
            w.writerow(rows[key])
    print(f"Seed rows: {len(rows)} | not found: {len(missing)}")
    for m in missing:
        print("  not found:", m)


if __name__ == "__main__":
    main(*sys.argv[1:])
