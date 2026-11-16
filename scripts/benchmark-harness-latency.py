#!/usr/bin/env python3
"""Opt-in Oko harness measurements; quit Oko before --live. --report-from is offline."""

import argparse
from contextlib import contextmanager
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
from pathlib import Path
import plistlib
import re
import statistics
import subprocess
import tempfile
from threading import Thread
import uuid
from zoneinfo import ZoneInfo


ROOT = Path(__file__).resolve().parents[1]
EVALUATION = ROOT / "evaluations/harness-latency-2026-11-16"
VARIANTS = ("codex-app", "direct-same", "direct-lean")
COHORTS = ("short", "image", "follow-up")


def require_oko_stopped():
    result = subprocess.run(["/usr/bin/pgrep", "-x", "Oko"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode == 0:
        raise RuntimeError("Quit Oko before the live run; the measuring child uses Oko's existing sign-in home.")
    if result.returncode != 1:
        raise RuntimeError("Could not check whether Oko is running; the live run was not started.")


def fixture_stream(request):
    reply = "Fixture answer."
    for item in reversed(request["input"]):
        if item.get("role") != "user" or not isinstance(item.get("content"), list):
            continue
        for part in item["content"]:
            match = re.search(r"Remember this [a-z]+: ([A-Za-z]+)\. Reply with exactly ", part.get("text", ""))
            if match:
                reply = match[1]
                break
        break
    suffix = uuid.uuid4().hex
    response = {"id": f"resp_{suffix}"}
    item = {"id": f"msg_{suffix}", "type": "message", "role": "assistant", "phase": "final_answer", "content": []}
    rows = [
        {"type": "response.created", "response": response},
        {"type": "response.output_item.added", "item": item, "output_index": 0},
        {"type": "response.output_text.delta", "item_id": item["id"], "delta": reply, "output_index": 0, "content_index": 0},
        {"type": "response.output_item.done", "output_index": 0, "item": {**item, "content": [{"type": "output_text", "text": reply, "annotations": []}]}},
        {"type": "response.completed", "response": {**response, "end_turn": True, "usage": {"input_tokens": 20, "output_tokens": 2, "total_tokens": 22}}},
    ]
    return "".join(f"data: {json.dumps(row)}\n\n" for row in rows).encode()


@contextmanager
def capture_provider():
    """Capture an anonymous local fixture request. This never forwards upstream."""
    with tempfile.TemporaryDirectory(prefix="oko-harness-capture-") as temporary:
        folder = Path(temporary)

        class CaptureHandler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                if self.path != "/responses" or any("authorization" in key.lower() or "account" in key.lower() for key in self.headers.keys()):
                    self.send_error(403)
                    return
                try:
                    size = int(self.headers["Content-Length"])
                    if not 0 < size <= 8 * 1024 * 1024 or self.headers.get("Content-Encoding", "identity") != "identity":
                        self.send_error(400)
                        return
                    raw = self.rfile.read(size)
                    request = json.loads(raw)
                    turn = uuid.UUID(request["client_metadata"]["turn_id"])
                    answer = fixture_stream(request)
                    with (folder / f"{turn}.json").open("xb") as handle:
                        handle.write(raw)
                except (KeyError, ValueError, TypeError, AttributeError, OSError):
                    self.send_error(400)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream; charset=utf-8")
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)

        with ThreadingHTTPServer(("127.0.0.1", 0), CaptureHandler) as server:
            thread = Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                yield folder, server.server_port
            finally:
                server.shutdown()
                thread.join()


def metric(rows, key):
    return [row[key] for row in rows if key in row]


def median(values):
    return f"{statistics.median(values):.0f}" if values else "—"


def stats(values):
    values = sorted(values)
    return (f"{median(values)} / {values[math.ceil(.95 * len(values)) - 1]:.0f} / {values[0]:.0f} / {values[-1]:.0f}"
            if values else "—")


def cache_share(row):
    usage = row.get("usage", {})
    if usage.get("inputTokens", 0) and "cachedInputTokens" in usage:
        return usage["cachedInputTokens"] / usage["inputTokens"]
    return None


def paired_gap(rows, other, similar_cache=False):
    by_turn = {(row["round"], row["prompt"], row["variant"]): row for row in rows if "firstTextMS" in row}
    pairs = []
    for (round_no, prompt, variant), app in by_turn.items():
        if variant != "codex-app" or (peer := by_turn.get((round_no, prompt, other))) is None:
            continue
        if similar_cache:
            a, b = cache_share(app), cache_share(peer)
            if a is None or b is None or abs(a - b) > 0.05:
                continue
        pairs.append((app["firstTextMS"], peer["firstTextMS"]))
    if not pairs:
        return None, 0
    return statistics.median(a for a, _ in pairs) - statistics.median(b for _, b in pairs), len(pairs)


def report(data):
    measured = [row for row in data["samples"] if row["round"] > 0]
    completed = [row for row in measured if row["outcome"] == "completed"]
    decision = [row for row in completed if row["cohort"] in ("short", "image")]
    same, n_same = paired_gap(decision, "direct-same")
    lean, n_lean = paired_gap(decision, "direct-lean")
    expected = 9 * data.get("roundsPlanned", 5)
    if same is None or lean is None or min(n_same, n_lean) < expected:
        verdict = "No complete short/image comparison. A stop-rule case cannot be assigned from these rows."
    elif same >= 1000:
        verdict = "Provisional case 1 by the stated threshold: the Codex-to-replay gap is at least 1 s. The reconstruction cannot attribute that gap to Codex alone."
    elif lean >= 1000:
        verdict = "Provisional case 2 by the stated threshold: only the lean request shows a 1 s gain. The benchmark cannot identify which request changes account for it."
    else:
        verdict = "Provisional case 3 by the stated threshold: neither gap reaches 1 s. The earlier 3.77 s result did not reproduce under this reconstructed setup."

    lines = ["# Oko harness latency", "", "## Verdict", "", verdict, "", "## Numbers", "",
             "Milliseconds: median / p95 / fastest / slowest. Round 0 is excluded.", "",
             "| Variant | Cohort | Completed / samples | Failures | Tool use | First text | Finished |",
             "| --- | --- | ---: | ---: | ---: | ---: | ---: |"]
    for variant in VARIANTS:
        for cohort in COHORTS:
            rows = [row for row in measured if row["variant"] == variant and row["cohort"] == cohort]
            ok = [row for row in rows if row["outcome"] == "completed"]
            tools = sum(row["outcome"] == "toolUsing" for row in rows)
            lines.append(f"| {variant} | {cohort} | {len(ok)} / {len(rows)} | {len(rows) - len(ok) - tools} | {tools} | "
                         f"{stats(metric(ok, 'firstTextMS'))} | {stats(metric(ok, 'completedMS'))} |")
    lines.extend(["", "App minus direct, short and image cohorts, using the same prompt/round pairs:", ""])
    for other, full, count in (("direct-same", same, n_same), ("direct-lean", lean, n_lean)):
        similar, comparable = paired_gap(decision, other, similar_cache=True)
        overall = f"{full:.0f} ms" if full is not None else "unavailable"
        restricted = f"{similar:.0f} ms" if similar is not None else "unavailable"
        lines.append(f"- **{other}:** {overall} ({count} pairs); {restricted} ({comparable} pairs within 5 percentage points of cached input share).")

    failures = [row for row in data["samples"] if row["outcome"] == "failed"]
    if failures:
        lines += ["", "Failed samples (including warm-up; messages redacted before export):", ""]
        for row in failures:
            status = row.get("httpStatus", row.get("error", "unknown"))
            message = row.get("message", "No server message supplied.").replace("\n", " ")
            lines.append(f"- Round {row['round']}, {row['variant']}, {row['prompt']}: {status} — {message}")

    lines.extend(["", "## Request sizes", "", "Lengths are median UTF-8 bytes. Input and reasoning are median tokens. "
                  "Cache share is cached tokens divided by input tokens across rows that reported both.", "",
                  "| Variant | Instructions | Developer messages | Tools | Tool bytes | Input | Reasoning | Cache share |",
                  "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"])
    details = []
    for variant in VARIANTS:
        rows = [row for row in completed if row["variant"] == variant]
        requests = metric(rows, "request")
        usage = metric(rows, "usage")
        cache = [row["usage"] for row in rows if cache_share(row) is not None]
        share = f"{sum(u['cachedInputTokens'] for u in cache) / sum(u['inputTokens'] for u in cache):.1%}" if cache else "—"
        lines.append(f"| {variant} | {median(metric(requests, 'instructionsBytes'))} | {median(metric(requests, 'developerBytes'))} | "
                     f"{median([len(r['toolNames']) for r in requests])} | {median(metric(requests, 'toolBytes'))} | "
                     f"{median(metric(usage, 'inputTokens'))} | {median(metric(usage, 'reasoningTokens'))} | {share} |")
        fields = sorted({field for request in requests for field in request["fields"]})
        tools = sorted({tool for request in requests for tool in request["toolNames"]})
        if fields:
            details.append(f"- **{variant}:** fields `{', '.join(fields)}`; tools `{', '.join(tools)}`.")
    lines += [""] + details

    native = [row for row in completed if row["variant"] == "codex-app"]
    lines += ["", "## Where Codex's time goes", "",
              "Median offsets from submission in Swift (ms): " + ", ".join(f"{label} {median(metric(native, key))}" for label, key in
                   [("dispatch", "dispatchedMS"), ("acknowledgement", "acknowledgedMS"), ("reasoning", "firstReasoningMS"), ("first text", "firstTextMS")]) + ".",
              "Direct response headers (median ms): " + ", ".join(f"{variant} {median(metric([r for r in completed if r['variant'] == variant], 'responseHeadersMS'))}"
                  for variant in VARIANTS[1:]) + ".", "", "## Conditions", ""]
    for key in ("startedAt", "hardware", "os", "model", "effort", "codexVersion", "endpoint", "nativeTransport", "directTransport", "roundsPlanned", "stopReason", "stopMessage"):
        if key in data:
            value = data[key]
            if key == "startedAt":
                value = datetime.fromisoformat(value).astimezone(ZoneInfo("Asia/Kolkata")).isoformat()
            lines.append(f"- **{key}:** {value}")
    replays = sorted({row["replay"] for row in measured if row.get("replay")})
    if replays:
        lines.append(f"- **Replay kinds:** {', '.join(replays)}.")
    lines += ["- Network: workstation's ordinary connection; no separate RTT or path probe.",
              "- Native turns use the app's stdio transport and turn parameters with an isolated read-only profile. "
              "Request sizes for native turns are estimates from the credential-free capture, not measurements of the native wire payload.", ""]
    sign_in = (EVALUATION / "REPORT.md").read_text().split("## Sign-in route\n", 1)[1].split("\n## What was not done or not verified", 1)[0]
    lines += ["## Sign-in route", sign_in.rstrip(), "", "## What was not done or not verified", "",
              "- The replay is byte-for-byte from a credential-free local HTTP provider, which reconstructs the standard request. "
              "Native transport, internal metadata, connection warm-up, fixture history, and prompt-cache reuse may contribute to the replay gap. "
              "No supported-route token was minted and no public SIWC inference was run.",
              "- Codex's configuration can change approval context and optional tools; these rows do not measure the isolated effect of any one setting.",
              "- Only `recorded-*.sse` files present next to the JSON were captured; their envelopes are filtered and serialized for fixture use."]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--live", action="store_true", help="Run roughly 250 short turns using Oko sign-in; requires explicit authorization and Oko must be quit.")
    modes.add_argument("--report-from", type=Path, help="Render a report from safe JSON; no build, auth, or network.")
    parser.add_argument("--output", type=Path, help="A new directory for artifacts (defaults to a private temporary directory).")
    parser.add_argument("--derived-data", type=Path, help="Reuse a known-good build cache; the default is a fresh directory inside the output folder.")
    parser.add_argument("--fixtures-only", action="store_true", help="With --live, capture three parser fixtures without repeating the latency rounds.")
    args = parser.parse_args()
    if args.fixtures_only and not args.live:
        parser.error("--fixtures-only requires --live")
    if args.live:
        require_oko_stopped()
    if args.output:
        args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
        output = args.output.resolve()
    else:
        output = Path(tempfile.mkdtemp(prefix="oko-harness-latency-"))
    print(f"Benchmark output: {output}", flush=True)
    if args.report_from:
        (output / "REPORT.md").write_text(report(json.loads(args.report_from.read_text())))
        return 0

    build = args.derived_data.resolve() if args.derived_data else output / "Build"
    options = ["-project", "Oko.xcodeproj", "-scheme", "Oko", "-configuration", "Debug", "-destination", "platform=macOS,arch=arm64",
               "-derivedDataPath", str(build), "-parallel-testing-enabled", "NO"]
    # No credentials are read by the runner or passed in the environment or test plan.
    with (output / "build.log").open("w") as log:
        subprocess.run(["xcodegen", "generate", "--spec", "project.yml"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        subprocess.run(["xcodebuild", "build-for-testing", *options, "CODE_SIGNING_ALLOWED=NO"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
    products = build / "Build/Products"
    plans = list(products.glob("Oko*.xctestrun"))
    if len(plans) != 1:
        raise RuntimeError("Expected one Oko test plan. See build.log.")
    plan = plistlib.loads(plans[0].read_bytes())
    selected = products / ".harness-live.xctestrun"
    require_oko_stopped()
    with capture_provider() as (folder, port):
        for configuration in plan["TestConfigurations"]:
            for target in configuration["TestTargets"]:
                for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
                    target.setdefault(key, {}).update(OKO_HARNESS_BENCHMARK="live", OKO_HARNESS_BENCHMARK_OUTPUT=str(output),
                                                      OKO_HARNESS_CAPTURE_ROOT=str(folder), OKO_HARNESS_CAPTURE_PORT=str(port),
                                                      OKO_HARNESS_FIXTURES_ONLY="1" if args.fixtures_only else "0")
        selected.write_bytes(plistlib.dumps(plan))
        try:
            with (output / "test.log").open("w") as log:
                result = subprocess.run([
                    "xcodebuild", "test-without-building", "-xctestrun", str(selected), "-destination", "platform=macOS,arch=arm64",
                    "-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "2400",
                    "-maximum-test-execution-time-allowance", "2400", "-only-testing:OkoTests/HarnessLatencyBenchmarkTests/testLiveBenchmark",
                ], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
        finally:
            selected.unlink(missing_ok=True)
    results = output / "results.json"
    if results.exists():
        (output / "REPORT.md").write_text(report(json.loads(results.read_text())))
        print(f"Report: {output / 'REPORT.md'}")
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
