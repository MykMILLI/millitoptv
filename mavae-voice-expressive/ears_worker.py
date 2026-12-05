"""Whisper in its own process: on Windows, CTranslate2 and PyTorch crash when loaded together.

Protocol on stdin/stdout: the parent writes one JSON line {"n": <bytes>, "prompt": "..."} followed by
n bytes of audio; this process answers with one JSON line {"text", "seconds", "took"} or {"error"}.
The first line it writes is {"ready": true} (or {"error": ...}) once the model is loaded.
"""
import io
import json
import os
import sys
import time


def main() -> None:
    out = sys.stdout
    sys.stdout = sys.stderr  # library chatter must never reach the protocol
    try:
        from faster_whisper import WhisperModel
        threads = max(2, min(8, (os.cpu_count() or 4) // 2))
        model = WhisperModel(os.environ.get('MAVAE_STT_MODEL', 'small.en'), device='cpu', compute_type='int8',
                             cpu_threads=threads)
        out.write(json.dumps({'ready': True}) + '\n')
        out.flush()
    except Exception as e:  # noqa: BLE001
        out.write(json.dumps({'error': str(e)}) + '\n')
        out.flush()
        return
    stdin = sys.stdin.buffer
    while True:
        line = stdin.readline()
        if not line:
            return
        try:
            req = json.loads(line)
            audio = stdin.read(int(req['n']))
            started = time.time()
            segments, info = model.transcribe(io.BytesIO(audio), language='en', beam_size=1, vad_filter=True,
                                              initial_prompt=req.get('prompt') or None,
                                              condition_on_previous_text=False)
            text = ' '.join(s.text.strip() for s in segments).strip()
            reply = {'text': text, 'seconds': round(float(info.duration or 0), 2), 'took': round(time.time() - started, 2)}
        except Exception as e:  # noqa: BLE001 - an undecodable recording
            reply = {'error': str(e)[:300]}
        out.write(json.dumps(reply) + '\n')
        out.flush()


if __name__ == '__main__':
    main()
