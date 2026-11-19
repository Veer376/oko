"""Private offline PCM protocol shared by local providers; no device ownership."""
import base64
import json
import os
import sys
import threading
import time
from pathlib import Path

WIRE = sys.stdout
sys.stdout = sys.stderr
MAX_COMMAND = 4096
MAX_PHRASE = 120
PACKET_SAMPLES = 2400


def emit(kind, **fields):
    WIRE.write(json.dumps(dict(type=kind, **fields), separators=(",", ":")) + "\n")
    WIRE.flush()


def receive():
    line = sys.stdin.buffer.readline(MAX_COMMAND + 1)
    if not line:
        raise EOFError()
    if len(line) > MAX_COMMAND or not line.endswith(b"\n"):
        raise ValueError("command too large")
    value = json.loads(line)
    if not isinstance(value, dict):
        raise ValueError("invalid command")
    return value


def watch_parent(parent):
    while True:
        time.sleep(1)
        if os.getppid() != parent:
            os._exit(0)


def prepare_text(text, boundary, normalize):
    if boundary not in ("sentence", "clause", "continuation", "final") or not isinstance(text, str) or not text.strip():
        raise ValueError("invalid phrase")
    text = text.strip()
    if boundary in ("clause", "continuation"):
        if text.endswith((":", ";")):
            text = text[:-1] + ","
        elif text[-1] not in ".!?,-":
            text += ","
    text = normalize(text)
    if not text or len(text) > MAX_PHRASE:
        raise ValueError("normalized phrase too large")
    return text


def serve(backend):
    import numpy as np
    emit("ready", sampleRate=24000)
    while True:
        request = receive()
        ident = request.get("id")
        if request.get("type") != "synthesize" or not isinstance(ident, str) or not ident:
            raise ValueError("invalid synthesis request")
        text = prepare_text(request.get("text"), request.get("boundary"), backend.normalize)
        received = False
        for chunk in backend.generate(text):
            audio = np.asarray(chunk, dtype=np.float32).reshape(-1)
            if not audio.size or not np.isfinite(audio).all():
                raise ValueError("invalid audio")
            for offset in range(0, audio.size, PACKET_SAMPLES):
                pcm = (np.clip(audio[offset:offset + PACKET_SAMPLES], -1, 1) * 32767).astype("<i2").tobytes()
                emit("audio", id=ident, pcm=base64.b64encode(pcm).decode("ascii"))
                if receive() != dict(type="ack", id=ident):
                    raise ValueError("invalid acknowledgement")
                received = True
            del audio, chunk
        if not received:
            raise ValueError("empty synthesis")
        backend.completed()
        emit("done", id=ident)


def run(load):
    threading.Thread(target=watch_parent, args=(os.getppid(),), daemon=True).start()
    os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1",
                      TOKENIZERS_PARALLELISM="false", OMP_NUM_THREADS="4", MKL_NUM_THREADS="4")
    try:
        backend = load(Path(sys.argv[1]), sys.argv[2:])
    except Exception:
        emit("unavailable")
        return 1
    serve(backend)
    return 0


def main(load):
    try:
        raise SystemExit(run(load))
    except (EOFError, BrokenPipeError):
        pass
    except Exception:
        try:
            emit("failed")
        except BrokenPipeError:
            pass
        raise SystemExit(1)
