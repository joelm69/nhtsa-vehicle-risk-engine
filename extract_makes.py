# extract_makes.py
import requests   # library for calling APIs
import json       # library for saving JSON files
import os         # library for creating folders

# 1. The URL you opened in Step 1
url = "https://vpic.nhtsa.dot.gov/api/vehicles/GetMakesForVehicleType/car?format=json"

# 2. Call the API (hint: requests.___(url))
response = requests.get(url)

# 3. Turn the response into a Python dictionary
data = response.json()

# 4. Make sure the folder exists (this line is done for you)
os.makedirs("data/raw", exist_ok=True)

# 5. Save the dictionary to a file
with open("data/raw/makes.json", "w") as f:
    json.dump(data, f)

# 6. Print how many makes were saved (hint: which label held the number in Step 1?)
print("Saved", data["Count"], "makes")