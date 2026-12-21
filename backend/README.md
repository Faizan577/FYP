# Crop recommendation backend

This FastAPI service trains a location-, season-, and weather-aware crop
classifier from the supplied ground-truth workbook and uses NASA POWER for
weather during both training and prediction. The source workbook is copied
here unchanged; training writes a separate crop-only CSV and model artifacts.

## Dataset and model

The original dataset is `backend/dataset/original_ground_truth_dataset.xlsx`.
The source workbook is read-only during preprocessing. Description values are
standardized using a generated mapping. Training is restricted to Rice, Wheat,
Cotton, Sugarcane, Maize, Sorghum, Millet, Barley, Chickpea, Groundnut,
Sesame, Rapeseed Mustard, Sunflower, and Tobacco; classes with fewer than 50
valid observations are also excluded. Mixed/intercrop, fruit, vegetable, tree,
ornamental, and non-crop labels are not trained. Aliases such as `Maize
(Corn)`, `Ground nuts/Peanuts`, and `Sesame (Til)` map to canonical labels.
The source workbook is never modified. Dates are parsed from Excel serial
values or day-first date strings, and Month is derived from Date.

For each crop observation, training joins NASA POWER daily temperature
(`T2M`), rainfall (`PRECTOTCORR`), and humidity (`RH2M` when available) for
that observation's date. Requests are grouped into approximate POWER
0.5-degree latitude by 0.625-degree longitude cells and cached individually,
so completed work is reused if training is retried. The exact coordinates
remain model features; missing daily values are imputed by the training
pipeline, and humidity is included only when NASA provides it.

The Random Forest uses Latitude, Longitude, Province, District, Season, Month,
Temperature, Rainfall, and Humidity when available. Categorical fields are
one-hot encoded. The API derives Province/District from the nearest crop
observation and chooses the most common historical season for that region and
month (falling back to the wider province or dataset).

## Run on Windows

From `backend`:

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
python -m model.train_model
$env:ADMIN_BOOTSTRAP_EMAIL = "admin@example.com"
$env:ADMIN_BOOTSTRAP_PASSWORD = "use-a-unique-password-of-at-least-12-characters"
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

### Admin Portal

The portal is served by the existing FastAPI backend at
`http://localhost:8000/admin`. Before starting the API, configure
`ADMIN_BOOTSTRAP_EMAIL` and `ADMIN_BOOTSTRAP_PASSWORD` in the process
environment; there is no built-in admin account. The first configured
administrator is provisioned as a superadmin. Admin accounts and portal data
are stored in the central SQLite database at `backend/data/admin.sqlite3` by
default; override it with `ADMIN_DATABASE_PATH`.

For local development on a physical Android device, connect it over USB with
USB debugging enabled, then run the following from the project root:

```powershell
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb devices
& $adb reverse tcp:8000 tcp:8000
flutter run --dart-define=BACKEND_BASE_URL=http://localhost:8000
```

For the Android emulator use `http://10.0.2.2:8000` instead. Existing local
accounts are copied on the owner's next successful sign-in; their genuine
land listings sync the next time they open the Community listing flow.
Device-local records remain in
place. Sample listings are excluded. Admin moderation is stored centrally and
is applied to marketplace results when the app can reach the backend.

The mobile profile schema has no general role field. Farmer status is derived
from the real, owner-linked farmer profiles and syncs when a profile is added
or the farmer directory is opened. Gardener and landowner role totals remain
unavailable unless the app provides explicit records; they are not inferred
from private contacts or interactions.
This service uses a separate environment-provisioned admin identity because
the existing mobile sign-in is device-local and has no admin role. It does not
expose user passwords to the portal.

The local database remains the mobile app's source of truth. Existing sessions
must sign in once before their profile can be synchronized; the password is
sent only to the configured backend (use HTTPS outside local development) and
stored there as a PBKDF2 hash. Local password recovery performed while signed
out cannot update the central credential mirror. Those users can continue
using local authentication, but central sync remains unavailable until a
secure central recovery flow is integrated.
Suspension is enforced on sign-in and session restoration when the backend is
reachable; the local-first app can continue offline.

For production, serve the backend over HTTPS, set `ADMIN_COOKIE_SECURE=1`, use
a strong secret-managed bootstrap password, and restrict network access to the
admin endpoint. Do not use the development HTTP URLs or credentials in
production.

By default, training reads `backend/dataset/original_ground_truth_dataset.xlsx`
and requests the historical NASA POWER data needed for training. Completed
weather cells are cached in `backend/dataset/nasa_power_weather_cache/`.
Training creates:

- `backend/dataset/processed_crop_dataset.csv`
- `backend/dataset/description_mapping.csv`
- `backend/model/crop_model.pkl`
- `backend/model/preprocessors.pkl`
- `backend/model/training_report.json`

The report includes the final class distribution, stratified 80/20 holdout
accuracy, macro precision/recall/F1, confusion matrix, grouped feature
importance, and metrics compared with the previous report. The comparison
notes that the previous model covered a broader set of classes, so the scores
are not a like-for-like benchmark.

Override locations with `--source`, `--processed-output`, `--model-dir`, and
`--weather-cache`; use `--mapping-output` and `--report-output` to change the
mapping and report paths. Set `CROP_MODEL_DIR` to use another model directory.
Set `CORS_ORIGINS` to a comma-separated allowlist when serving Flutter Web;
native Flutter clients do not require browser CORS.

## Model experiments

The optional experiment suite compares Random Forest parameter/weight
settings with Gradient Boosting and XGBoost using stratified cross-validation.
It uses the already processed dataset and writes `model/experiments_report.json`
without replacing the deployed model. XGBoost is intentionally kept out of
runtime requirements:

```powershell
python -m pip install -r requirements-experiments.txt
python -m model.run_experiments
```

## API

The model and preprocessing pipeline are loaded once during API startup and
reused for each request. The endpoint fetches recent NASA POWER data, assembles
the same numeric and categorical input features used by training, then returns
the top three predictions.

`POST /recommend-crop`

```json
{
  "latitude": 31.5204,
  "longitude": 74.3587
}
```

Response:

```json
{
  "location": "Lahore, Punjab",
  "weather": {
    "temperature": 30.0,
    "rainfall": 1.2,
    "humidity": 58.0
  },
  "recommendations": [
    {"crop_name": "Rice", "confidence_percentage": 42.5},
    {"crop_name": "Maize", "confidence_percentage": 21.3},
    {"crop_name": "Wheat", "confidence_percentage": 12.7}
  ]
}
```

Coordinates must be decimal degrees (`latitude`: -90 to 90,
`longitude`: -180 to 180). Invalid input returns HTTP 422. NASA POWER's latest
usable daily temperature/rainfall reading from recent periods (up to 180 days)
is used for inference; humidity is nullable when unavailable. Weather-service
failures return HTTP 502, while model prediction failures return HTTP 500.
`GET /health` checks service availability. Interactive API documentation is
available at `/docs` and `/redoc`. Flutter mobile clients can POST the same
JSON over HTTPS; browser CORS configuration is only required for Flutter Web.

Weather inputs are historical observations, not a forecast. Model confidence
is a classifier probability and should not be interpreted as a guarantee of
suitability.

The serialized artifacts are version-checked against the installed Pandas and
scikit-learn versions. Re-run training after changing either dependency.

## Garden plant recommendation and health

The Garden recommendation endpoint filters the cleaned plant data using exact
sunlight and care-level matches, then applies the optional growth, soil, and
adjacent-care fallbacks. It does not use a model or ranking score.

From the repository root, regenerate `dataset for plant recommendation/plants_clean.csv`
from the cp1252 source with:

```powershell
python backend\clean_dataset.py
```

`POST /recommend` accepts `sunlight` (`Full Sun`, `Partial Sun`, or `Low
Light`), `care_level` (`Low`, `Regular`, or `High`), and optional `soil` and
`growth` values. It returns filtered plant records with their care and
health-support fields.

`POST /health-analysis` accepts multipart fields `image` and `plant_name`.
At startup the API loads
`linkanjarad/mobilenet_v2_1.0_224-plant-disease-identification` once through
Transformers; it does not train a model. The first startup downloads the model
if it is not already in the Hugging Face cache. Results are filtered by the
selected plant species using the model's `id2label` configuration and include
a confidence, care tips, and an expert-diagnosis disclaimer.

Run backend tests from `backend`:

```powershell
python -m unittest discover -s tests
```

Install the requirements in a Python environment supported by PyTorch and
Transformers before starting the API.

## Satellite land analysis

`POST /analyze-land` is a separate Sentinel Hub Statistical API integration; it
does not use or change the crop recommendation model or endpoint. Configure
`SENTINEL_HUB_CLIENT_ID` and `SENTINEL_HUB_CLIENT_SECRET` in the backend
environment. Never put these credentials in the Flutter app.

Request:

```json
{
  "geometry": {
    "type": "Polygon",
    "coordinates": [[[74.35, 31.52], [74.351, 31.52], [74.351, 31.521], [74.35, 31.521], [74.35, 31.52]]]
  },
  "start_date": "2026-11-01",
  "end_date": "2026-11-20"
}
```

Coordinates use GeoJSON longitude/latitude order. The polygon must be valid,
closed, between 0.01 and 1,000 hectares, and use a date range of at most 366
days ending no later than today. Invalid requests return HTTP 422.

Response:

```json
{
  "vegetation_percentage": 68.2,
  "bare_land_percentage": 18.4,
  "cloud_percentage": 7.1,
  "average_ndvi": 0.47,
  "analysis_status": "conclusive",
  "observation_date": "2026-11-18"
}
```

Percentages and NDVI are `null` when no usable observation is available.
`analysis_status` is `inconclusive` when there is no data, provider access
fails, or cloud coverage reaches 60 percent. Land cover is an NDVI-derived
estimate and does not identify a specific crop or confirm a plantation.
