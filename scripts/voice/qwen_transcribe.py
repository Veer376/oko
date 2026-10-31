#!/usr/bin/env python3
"""App worker: recognize a WAV, print exactly one final transcript."""
import argparse
import os
import sys
import json

parser = argparse.ArgumentParser()
parser.add_argument("model")
parser.add_argument("wav", nargs="?")
parser.add_argument("--vocabulary", default="")
parser.add_argument("--serve", action="store_true")
args = parser.parse_args()
if args.model not in ("mlx-community/Qwen3-ASR-0.6B-bf16", "mlx-community/Qwen3-ASR-1.7B-bf16"):
    sys.exit(2)
if not args.serve and not args.wav:
    parser.error("wav is required for one-shot transcription")
os.environ["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
from mlx_audio.stt import load
import contextlib
with contextlib.redirect_stdout(sys.stderr):
    model = load(args.model)

if args.serve:
    print(json.dumps({"ready": True}), flush=True)
    for line in sys.stdin:
        try:
            request = json.loads(line)
            terms = request.get("vocabulary", [])[:40]
            options = {"max_tokens": 2048}
            if terms:
                options["hotwords"] = terms
            with contextlib.redirect_stdout(sys.stderr):
                result = model.generate(request["path"], **options)
            print(json.dumps({"id": request["id"], "text": result.text}), flush=True)
        except Exception:
            print(json.dumps({"id": request.get("id", ""), "error": "inference"}), flush=True)
    sys.exit(0)

terms = [part.strip() for part in args.vocabulary.split(",") if part.strip()]
options = {"max_tokens": 2048}
if terms:
    options["hotwords"] = terms[:40]
result = model.generate(args.wav, **options)
sys.stdout.write((result.text if hasattr(result, "text") else str(result)).strip() + "\n")
