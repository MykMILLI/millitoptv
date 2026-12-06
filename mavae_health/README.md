# Mavae for Android

Mavae on your phone, in two tabs:

- **Mavae**: her Home Hub app (chat, voice, saved conversations), able to do things on this phone. Say or type:
  - "set an alarm for 6:30", "timer 10 minutes"
  - "call Rachel", "text Rachel I'm on my way" (opens Messages pre-filled; you tap send)
  - "navigate to Costco", "open Spotify", "turn on the flashlight"
  - "volume 40%", "pause the music", "next song", "do not disturb on", "find my phone", "what's my battery"
  - "wifi settings"

  House things ("turn off the kitchen light") still go to Home Assistant through Home Hub.
- **Health**: Galaxy Watch → Samsung Health → Health Connect → Home Hub Fitness (workouts, steps, calories, heart rate, sleep, weight).

## Build and share (on the Windows PC)

```
cd C:\clones\MILLITOPTV
powershell -ExecutionPolicy Bypass -File tools\build-mavae-health.ps1
```

This puts `Mavae.apk` on your Desktop. In Home Hub, an admin opens **Fitness → ⚙️ Connect → Upload the app**. Everyone then downloads it from there, or scans the QR code with their phone camera.

## On the phone

1. Download and install **Mavae.apk**. Android asks once to allow installs from your browser.
2. Open Mavae and sign in to Home Hub (your usual email and password).
3. The first time you ask for something, Android asks for that permission: contacts (to call or text people by name), phone (to dial straight through), microphone, Do Not Disturb.
4. For health: in **Samsung Health → Settings → Health Connect**, turn sharing on. Then in the Mavae **Health** tab, enter your sync code (Home Hub → Fitness → ⚙️ Connect → Make a sync code), tap **Allow Health Connect**, **Sync now**, and turn on **Sync every hour**.
