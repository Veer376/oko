"""Experimental Chatterbox worker. Private stdio protocol; never owns playback.

One request at a time. Every PCM packet requires an acknowledgement, propagating
native playback backpressure to inference instead of accumulating audio in RAM.
The parent owns termination/reaping and the idle deadline.
"""
import sys
import os
import json
import base64
import threading
import time

WIRE = sys.stdout
sys.stdout = sys.stderr  # MLX/model progress output must never enter the protocol.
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
            os._exit(0)  # Also release weights if Companion crashes.


def main():
    threading.Thread(target=watch_parent, args=(os.getppid(),), daemon=True).start()
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["TRANSFORMERS_OFFLINE"] = "1"
    os.environ["TOKENIZERS_PARALLELISM"] = "false"
    try:
        from pathlib import Path
        from importlib.metadata import version
        if version("mlx-audio") != "0.5.9":
            raise ValueError("unsupported runtime")
        import mlx.core as mx
        import numpy as np
        from mlx_audio.tts.utils import load_model
        path = Path(sys.argv[1])
        config = json.loads((path / "config.json").read_text())
        if config.get("model_type") != "chatterbox_turbo" or config.get("quantization", {}).get("bits") != 4:
            raise ValueError("expected Turbo 4-bit")
        model = load_model(path, lazy=False)
        mx.synchronize()
        if model.sample_rate != 24000 or model.tokenizer is None or model._conds is None:
            raise ValueError("incomplete model")
    except Exception:
        emit("unavailable")  # No raw dependency errors or paths in app diagnostics.
        return 1
    emit("ready", sampleRate=24000)
    while True:
        request = receive()
        ident = request.get("id")
        text = request.get("text")
        if request.get("type") != "synthesize" or not isinstance(ident, str) or not isinstance(text, str):
            raise ValueError("invalid synthesis request")
        if not text.strip() or len(text) > MAX_PHRASE:
            raise ValueError("invalid phrase")  # Never let punc_norm invent speech for empty text.
        for result in model.generate(text=text, stream=True, streaming_interval=0.5, split_pattern=None):
            mx.eval(result.audio)
            audio = np.asarray(result.audio, dtype=np.float32).reshape(-1)
            if not audio.size or not np.isfinite(audio).all():
                raise ValueError("invalid audio")
            # Bound each pipe frame and each native append, even if MLX returns
            # an unexpectedly large final chunk. Retain at most one MLX chunk.
            for offset in range(0, audio.size, PACKET_SAMPLES):
                pcm = (np.clip(audio[offset:offset + PACKET_SAMPLES], -1, 1) * 32767).astype("<i2").tobytes()
                emit("audio", id=ident, pcm=base64.b64encode(pcm).decode("ascii"))
                ack = receive()
                if ack != dict(type="ack", id=ident):
                    raise ValueError("invalid acknowledgement")
            del audio, result
        mx.synchronize()
        mx.clear_cache()  # Retains weights; only process exit actually unloads them.
        emit("done", id=ident)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (EOFError, BrokenPipeError):
        pass
    except Exception:
        try:
            emit("failed")
        except BrokenPipeError:
            pass
        raise SystemExit(1)
