# Mavae Health (Android)

Sends Galaxy Watch data to the Home Hub **Fitness** page:

Galaxy Watch → Samsung Health → **Health Connect** → this app → `POST https://hub.millitop.net/api/health-sync`

It sends workouts (type, time, calories, distance, steps, average and max heart rate), daily steps, active calories, resting heart rate, sleep, weight, body fat and food logged in Samsung Health. It never writes to Health Connect.

## Build (on the Windows PC)

```
cd C:\clones\MILLITOPTV
powershell -ExecutionPolicy Bypass -File tools\build-mavae-health.ps1
```

The script creates the Android project the first time (`flutter create`), adds the Health Connect permissions, builds the APK, and copies `MavaeHealth.apk` to your Desktop.

## Set up on the phone

1. Install the APK (allow installs from your file manager or browser once).
2. In **Samsung Health → Settings → Health Connect**, turn on sharing, so your watch data reaches Health Connect.
3. In Home Hub, open **Fitness → ⚙️ Connect → Make a sync code**.
4. In Mavae Health, enter the Home Hub address and the sync code, tap **Allow Health Connect** (allow everything, including background access), then **Sync now**, and turn on **Sync every hour**.

Each family member uses their own sync code on their own phone. A new code replaces the old one.
