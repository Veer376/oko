#!/usr/bin/env python3
"""Score recorded model points against screenshot-pixel targets. No model/network calls."""
import argparse
import hashlib
import json
import math
import platform
import struct
from datetime import datetime, timezone
from pathlib import Path


def number(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError("coordinates and bounds must be finite numbers")
    return value


def evaluate(manifest_path, predictions_path):
    manifest_bytes, prediction_bytes = manifest_path.read_bytes(), predictions_path.read_bytes()
    manifest, predictions = json.loads(manifest_bytes), json.loads(prediction_bytes)
    if not manifest.get("model") or manifest["model"] != predictions.get("model"):
        raise ValueError("manifest and prediction model must match")
    cases = manifest["cases"]
    points = predictions["cases"]
    if not cases or len({c["id"] for c in cases}) != len(cases):
        raise ValueError("manifest needs nonempty, unique cases")
    if len({p["id"] for p in points}) != len(points) or {p["id"] for p in points} != {c["id"] for c in cases}:
        raise ValueError("predictions must cover each case exactly once")
    points = {p["id"]: p for p in points}
    results = []
    for case in cases:
        image = (manifest_path.parent / case["image"]).resolve()
        data = image.read_bytes()
        if data[:8] != b"\x89PNG\r\n\x1a\n" or len(data) < 24 or data[12:16] != b"IHDR":
            raise ValueError("fixtures must be PNG screenshots")
        width, height = struct.unpack(">II", data[16:24])
        x, y, w, h = map(number, case["targetBounds"])
        if not (0 <= x < width and 0 <= y < height and w > 0 and h > 0 and x+w <= width and y+h <= height):
            raise ValueError("target bounds must lie inside the delivered screenshot")
        px, py = number(points[case["id"]]["x"]), number(points[case["id"]]["y"])
        results.append({"id": case["id"], "imageSHA256": hashlib.sha256(data).hexdigest(),
                        "passed": x <= px < x+w and y <= py < y+h})
    version = platform.mac_ver()[0].split(".")
    version = ".".join((version + ["0", "0"])[:3]) if version[0] else "unavailable"
    correct = sum(case["passed"] for case in results)
    return {"model": manifest["model"], "macOSVersion": version,
            "createdAt": datetime.now(timezone.utc).isoformat(),
            "manifestSHA256": hashlib.sha256(manifest_bytes).hexdigest(),
            "predictionsSHA256": hashlib.sha256(prediction_bytes).hexdigest(),
            "caseCount": len(results), "correctCount": correct, "allPassed": correct == len(results), "cases": results}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("predictions", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = evaluate(args.manifest, args.predictions)
    except (ValueError, KeyError, OSError, TypeError) as error:
        parser.error(str(error))
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    args.output.chmod(0o600)
    print(f"{result['correctCount']}/{result['caseCount']} targets correct; report: {args.output}")
    raise SystemExit(0 if result["allPassed"] else 1)
