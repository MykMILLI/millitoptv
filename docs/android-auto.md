# MILLITOP TV in Android Auto

MILLITOP TV is an Android Auto **media app**: your music, podcasts and Mavae on the
car screen, steering-wheel buttons and "Hey Google". Video (Movies & Series, Live TV)
never plays while driving; that is an Android Auto rule.

## First-time setup (once per phone)

1. On the phone, open MILLITOP TV, pick your profile and sign in to **Music** once.
   The car uses the last profile you used on the phone.
2. Because the APK is sideloaded (not from the Play Store), Android Auto hides it
   until you allow unknown sources:
   - Open **Android Auto settings** on the phone (Settings > Connected devices >
     Android Auto, or the Android Auto app).
   - Scroll to **Version** and tap it about 10 times until developer settings unlock.
   - Open the three-dot menu > **Developer settings** > turn on **Unknown sources**.
   - Disconnect and reconnect the car (or restart Android Auto).
   - In Android Auto **Customize launcher**, make sure MILLITOP TV is ticked.

   This was the usual reason MILLITOP TV "didn't show up" in the car before.

## What you get in the car

| Tab | Contents |
|---|---|
| Listen now | Shuffle my favourites, Shuffle my library, Recently played |
| Library | Playlists (grid), Favourites, Stations |
| Podcasts | Continue listening, Up next, every show you follow |
| Mavae | One-tap questions (drive music, today's calendar, suggestions) |

- **Search** (magnifier / microphone in the car): results start with **Ask Mavae**,
  then matching songs and followed podcasts.
- **Voice**: "Hey Google, play The Beatles on MILLITOP TV", "Hey Google, play Morning
  Brief podcast on MILLITOP TV", "Hey Google, play MILLITOP TV" (resumes, or shuffles
  your favourites).
- **Mavae by voice**: open MILLITOP TV on the car screen, tap the microphone and say
  "Ask Mavae what's on my calendar" (or just ask a question: what / when / how /
  should ...). From the home screen, phrase it as a play request so Google Assistant
  hands it to the app: "Hey Google, play Mavae what's on my calendar on MILLITOP TV".
  She answers in her own
  voice in one or two sentences (the full reply is on the screen), and if she picks
  music, it starts playing right after. Anything that needs a confirmation (for example
  scheduling a recording) is left on the phone for when you've stopped.
- **Controls**: play/pause, next/previous track (podcasts: +30 s / -15 s), seek,
  steering-wheel and Bluetooth buttons, all working with the phone locked and the app
  closed.

## How it works (for developers)

- `lib/car/car_library.dart` builds the browse tree and search from the last active
  profile (`HomePreferences.lastActiveProfileId`), the Navidrome server
  (`NavidromeClient.playlistSummaries`, starred, search, random), play history,
  stations and podcasts. No screen needs to be open.
- `lib/car/car_controller.dart` routes car requests to music (the Music screen when it
  is open, otherwise `MusicMiniPlayerService`, which can now own a player), podcasts
  (`PodcastPlayback`) and Mavae (`MavaeAgentService` + her own voice).
- `lib/services/audio_background_service.dart` is the media session: car ids, search,
  play-from-search and transport go to the controller; root extras turn on search and
  content styles; `carBrowseVersion` (profile / Music sign-in changes) makes the car
  reload its lists. It starts first thing in `main()` because Android Auto may launch
  the app in the background.
- Setup problems (no profile, not signed in to Music) appear in the car as a readable
  message instead of an empty list.
- Tests: `test/car_android_auto_test.dart`.

## Testing without a car

Use Google's Desktop Head Unit (DHU): install "Android Auto Desktop Head Unit Emulator"
from the SDK Manager, enable Android Auto developer settings on the phone, choose
**Start head unit server**, then run `adb forward tcp:5277 tcp:5277` and
`desktop-head-unit.exe` from `%LOCALAPPDATA%\Android\Sdk\extras\google\auto`.

## Known limits

- Playing from the car while the Music screen is open on the phone goes through the
  Music screen; opening the Music screen while the car is already playing hands
  playback to the screen (the car's track stops).
- Android Auto shows artwork from your music server; if the server is not reachable
  from the phone, items show without artwork.
