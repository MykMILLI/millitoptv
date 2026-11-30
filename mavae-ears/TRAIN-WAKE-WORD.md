# Training a "Hey Mavae" wake-word model (stage 3)

Out of the box, Mavae's ears find "Hey Mavae" by quickly transcribing short
phrases with Whisper and checking how they start. That works on day one, but
it does a little work for every short thing said near a listening device.

A trained openWakeWord model listens for the sound of "Hey Mavae" itself:
lighter, faster and more reliable. Once it exists, copy it to the ears and
they switch to it automatically.

## 1. Train it (about an hour, no recordings needed)

The training tools make thousands of synthetic "Hey Mavae" clips with
text-to-speech, so you don't record anything. Any of these produce an
`.onnx` file:

- **Google Colab:** the community "openwakeword-colab-2026" notebook (linked
  from the Home Assistant forum thread "Colab notebooks to train your custom
  openWakeWord or microWakeWord"). Set the target phrase to `hey mavae`.
- **Docker on the AI server:** `briankelley/atlas-voice-training` or
  `livekit-wakeword`, with the phrase `hey mavae`.

Preview the generated clips first and make sure the TTS says "ma-VAY". If it
doesn't, spell it the way it should sound (for example `hey mah vay`).

## 2. Install it

Copy the model onto the AI server, into the ears' data volume:

```
docker cp hey_mavae.onnx mavae-ears:/data/models/hey_mavae.onnx
docker restart mavae-ears
```

`GET /health` then reports `"wake": "model"`. Delete the file and restart to
go back to Whisper wake words.

## 3. Tune it

- Too many false wakes (TV, conversation): raise `WAKE_THRESHOLD` (default 0.5).
- Missed wakes: lower it a little.
- With voices enrolled, the ears already ignore wake words from voices they
  don't know (turn off with the device's "Answer anyone" setting).
