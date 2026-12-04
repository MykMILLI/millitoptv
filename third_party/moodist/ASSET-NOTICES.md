Moodist sleep-sound asset manifest (pinned import)
==================================================

Source repository: https://github.com/remvze/moodist
Pinned upstream commit: `11c0be2200116a3635880d600fd6953899cc51a3`

Upstream code references inspected:
- `src/hooks/use-sound.ts`
- `src/components/sounds/sound/sound.tsx`
- `src/data/sounds/rain.tsx`
- `src/data/sounds/noise.tsx`
- `src/helpers/path.ts`

Selected upstream assets (verified against the pinned commit before conversion):

| Upstream path | Size (bytes) | SHA-256 |
|---|---:|---|
| `public/sounds/rain/heavy-rain.mp3` | 541741 | `6910161b347a4f616bc42d0b3118982c243d149fe45e55fef74c9a9e1aa08560` |
| `public/sounds/rain/thunder.mp3` | 2193449 | `c96dde1068d5c96a40ad47cccc767a88d907b3d3fdcb84819e18b81dcd6bd2bd` |
| `public/sounds/noise/white-noise.wav` | 1676232 | `02ccb2013118b57c76607f7e3e5d9d479e5a9aaa7868e1a07194cde77c0ea6dd` |
| `public/sounds/noise/pink-noise.wav` | 1676972 | `075eecefd60c4103da3ec8672db1c96ba54f073f8a5bc4e7cc1b587c96854fb4` |

Modified files bundled in this repository (derived from the files above):

| Local path | Derived from | Size (bytes) | SHA-256 |
|---|---|---:|---|
| `assets/native/sleep_sounds/moodist/rain/heavy-rain-loop.flac` | `heavy-rain.mp3` | 2460639 | `ddfd2d096c8ceda8ad83b2ccad58706c0e9b38a9fe6eceebecd7952875e9349d` |
| `assets/native/sleep_sounds/moodist/rain/thunder-loop.flac` | `thunder.mp3` | 2416160 | `434afb7f184cadb6a60b12af32e21f8f61d10c8385af3cc5718cd37cfa058b36` |
| `assets/native/sleep_sounds/moodist/noise/white-noise-loop.flac` | `white-noise.wav` | 742268 | `ea06c36657ab8880c57edaae57d7a90e17a79aa65a6fcc495c2cd58cb22c4ba9` |
| `assets/native/sleep_sounds/moodist/noise/pink-noise-loop.flac` | `pink-noise.wav` | 752216 | `9ec7a49c262280dc53838f67eeb2b035e99837572bc8f9d1577d1aa309c87cc1` |

Modifications: each recording was decoded and its last seconds crossfaded
(equal-power) into its start so it loops without a click: 2 s for heavy rain,
1 s for white and pink noise. Thunder already starts and ends in silence and
was only converted. All four were saved as 16-bit 44.1 kHz FLAC.

Playback: the native apps play the files with SoLoud (flutter_soloud), every
sound a looping voice in one mixer; the browser build uses media_kit. No
Moodist or Howler.js code is bundled.

License notes
-------------

- Moodist code is MIT licensed (`third_party/moodist/LICENSE`).
- Moodist upstream README states some sound files are third-party and may be under Pixabay Content License and/or CC0.
- Upstream does not provide per-file provenance/license mapping in-repo for these four files; this repository therefore preserves upstream attribution context but cannot assert a file-by-file source provider beyond Moodist’s published statement.
