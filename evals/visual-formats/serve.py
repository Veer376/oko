#!/usr/bin/env python3
"""Serves the repository root for the eval viewer and the canvas specimens, and saves reviews.

    python3 evals/visual-formats/serve.py            then open http://127.0.0.1:4178/

    GET  /                          → the viewer
    GET  /api/runs                  → every run with a short summary
    GET  /api/run?name=<run>        → its run.json, the answers present, review.json and voice/index.json if any
    POST /api/review?name=<run>     → replaces runs/<run>/review.json with the posted JSON

Everything else is a static file under the repository root. It listens on 127.0.0.1 only.
"""
from __future__ import annotations

import argparse
import json
import re
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parents[2]
RUNS = Path(__file__).resolve().parent / "runs"
NAME = re.compile(r"^[A-Za-z0-9._-]+$")


def run_dir(name: str | None) -> Path | None:
    if not name or not NAME.match(name):
        return None
    path = RUNS / name
    return path if (path / "run.json").is_file() else None


class Handler(SimpleHTTPRequestHandler):
    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, format: str, *args) -> None:  # keep the terminal quiet
        pass

    def send_json(self, value, status: int = 200) -> None:
        body = json.dumps(value).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        url = urlparse(self.path)
        if url.path == "/":
            self.send_response(302)
            self.send_header("Location", "/evals/visual-formats/viewer/")
            self.end_headers()
            return
        if url.path == "/api/runs":
            runs = []
            for path in sorted(RUNS.glob("*/run.json"), reverse=True):
                meta = json.loads(path.read_text(encoding="utf-8"))
                answers = list((path.parent / "answers").glob("*.json"))
                runs.append({
                    "name": path.parent.name,
                    "date": meta.get("date"),
                    "model": meta.get("model"),
                    "effort": meta.get("effort"),
                    "formats": meta.get("formats", []),
                    "tasks": len(meta.get("tasks", [])),
                    "repeats": meta.get("repeats"),
                    "jobs": len(meta.get("jobs", [])),
                    "answers": len(answers),
                })
            self.send_json({"runs": runs})
            return
        if url.path == "/api/run":
            path = run_dir(parse_qs(url.query).get("name", [None])[0])
            if not path:
                self.send_json({"error": "no such run"}, 404)
                return
            review = path / "review.json"
            voice = path / "voice" / "index.json"
            self.send_json({
                "run": json.loads((path / "run.json").read_text(encoding="utf-8")),
                "answers": sorted(p.name for p in (path / "answers").glob("*.json")),
                "key": json.loads((path / "key.json").read_text(encoding="utf-8")) if (path / "key.json").is_file() else {},
                "review": json.loads(review.read_text(encoding="utf-8")) if review.is_file() else None,
                "voice": json.loads(voice.read_text(encoding="utf-8")) if voice.is_file() else None,
            })
            return
        super().do_GET()

    def do_POST(self) -> None:
        url = urlparse(self.path)
        if url.path != "/api/review":
            self.send_json({"error": "not found"}, 404)
            return
        path = run_dir(parse_qs(url.query).get("name", [None])[0])
        if not path:
            self.send_json({"error": "no such run"}, 404)
            return
        length = int(self.headers.get("Content-Length", "0"))
        try:
            review = json.loads(self.rfile.read(length).decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            self.send_json({"error": "not JSON"}, 400)
            return
        if not isinstance(review, dict):
            self.send_json({"error": "expected an object"}, 400)
            return
        target = path / "review.json"
        tmp = target.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(review, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        tmp.replace(target)
        self.send_json({"saved": str(target.relative_to(ROOT))})


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=4178)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), partial(Handler, directory=str(ROOT)))
    print(f"Serving {ROOT} at http://127.0.0.1:{args.port}/")
    server.serve_forever()


if __name__ == "__main__":
    main()
