# Baghbani

Baghbani is a single-account Flutter app for agriculture, gardening, nurseries and community discovery.

## Run locally

1. Install Flutter and configure an Android, iOS, web or desktop target.
2. In a terminal, change to `backend` and start the API (see
   [`backend/README.md`](backend/README.md) for environment setup):

   ```powershell
   Set-Location backend
   python -m pip install -r requirements.txt
   python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
   ```

   The first startup downloads the plant-health model and may take a while.
   Wait for the server to finish startup, then confirm
   `http://localhost:8000/docs` opens.
3. Connect the Android device over USB with USB debugging enabled, then run:

```powershell
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb devices
& $adb reverse tcp:8000 tcp:8000
flutter pub get
flutter run --dart-define=BACKEND_BASE_URL=http://localhost:8000
```

`adb devices` should show the connected device. The reverse mapping lets the
phone reach the laptop's local FastAPI server through `localhost`; no Wi-Fi
address is needed. Reapply the reverse command after reconnecting the device.
If Android SDK is installed elsewhere, update `$adb` to that `platform-tools`
directory. Android debug builds allow cleartext HTTP for this local
development URL only.

## Crop recommendations on Android

The Crop Recommendation entry in the dashboard opens a protected flow: after
sign-in, the user returns to the feature intro, selects a farm on Google Maps,
and receives the top three recommendations with weather details.

Enable the Google Maps SDK for Android and billing for your Google Cloud
project. Put your key in the ignored `android/local.properties` file:

```properties
MAPS_API_KEY=your-restricted-android-maps-key
```

Gradle also accepts the `MAPS_API_KEY` environment variable or project
Gradle property. The key is injected by Gradle and should not be committed.
Restrict it to this app's Android package (`com.baghbani.baghbani`) and
the signing certificate used by your build.

For the Android emulator, use `http://10.0.2.2:8000` instead. For physical
Android development, use the USB reverse mapping above. Add the Maps key as
usual:

```powershell
$env:MAPS_API_KEY = "your-restricted-android-maps-key"
flutter run --dart-define=BACKEND_BASE_URL=http://localhost:8000
```

The backend API contract and OpenAPI docs are available in
`backend/README.md` and at `/docs`.

## Admin Portal

The functional admin portal is served by the FastAPI backend at
`http://localhost:8000/admin`. Configure `ADMIN_BOOTSTRAP_EMAIL` and
`ADMIN_BOOTSTRAP_PASSWORD` before starting the backend; see
[`backend/README.md`](backend/README.md) for setup, Flutter API URL configuration,
data sync behavior, and production security requirements.

The portal's central SQLite database is separate from each device's local
database. Existing accounts sync on their next successful sign-in, and genuine
land listings sync when their owner next opens the Community listings flow.
Legacy records remain on-device. Sample listings are excluded from admin data.
Farmer counts come from owner-linked farmer profiles; roles not explicitly
recorded by the app are shown as unavailable rather than inferred.

## Current scope

The current build includes onboarding, welcome, sign in, sign up, local password
update, profile editing, Help & Guide, notifications, a single dashboard, crop
recommendations, and tree recommendations.

Account data is stored on the current device with shared_preferences; passwords are hashed before local storage. This is a development-only local authentication flow. Connect a production identity service before using real accounts or password recovery. Password recovery currently updates the matching local account directly.

The supplied Figma file could not be read in this session because the Figma connector and browser access were unavailable. The current palette and components are an agriculture-inspired implementation and still need a visual pass against the Figma reference.
