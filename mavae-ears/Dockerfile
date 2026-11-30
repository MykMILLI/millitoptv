# Mavae's ears: wake word, speech-to-text and voiceprints, all local.
# Built and started by tools/setup-mavae-ears.ps1 on the AI server.
FROM python:3.11-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends libsndfile1 ffmpeg \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
# CPU PyTorch (voiceprints only need a little); Whisper uses CTranslate2.
RUN pip install --no-cache-dir torch torchaudio --index-url https://download.pytorch.org/whl/cpu
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# Optional: a trained "Hey Mavae" model (see TRAIN-WAKE-WORD.md). Whisper is used if this fails.
RUN pip install --no-cache-dir openwakeword onnxruntime || echo "openWakeWord not installed; Whisper wake words will be used"

COPY ears_core.py app.py test_ears_core.py ./
RUN python -m pytest -q test_ears_core.py

ENV DATA_DIR=/data
EXPOSE 8790
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8790", "--ws-max-size", "1048576"]
