#!/usr/bin/env python3
"""Time plain Responses requests on one route, with no Oko or Codex in the path.

Routes (both POST https://api.openai.com/v1/responses, the endpoint the Oko harness uses):
  oko-signin  Oko's own Sign in with ChatGPT access token, read from Oko's credential file
  api-key     OPENAI_API_KEY from ~/.config/projects/.env

Method mirrors the 2026-11-14 direct-subscription benchmark: httpx over HTTP/2 with the system
trust store, one connection warmed by GET /v1/models, then sequential streamed trials.
Credentials are never printed or stored, and tokens are never refreshed (Oko owns rotation).
"""
import argparse
import asyncio
import datetime
import json
from pathlib import Path
import ssl
import statistics
import sys
import time

import httpx
import truststore

ROOT = Path(__file__).resolve().parent
API = "https://api.openai.com/v1"
OKO_ACCOUNTS = Path.home() / "Library/Application Support/MacVoiceCompanion/Harness/accounts.json"
ENV_FILE = Path.home() / ".config/projects/.env"
APPLE_EPOCH = 978307200  # Swift's JSONEncoder stores Date as seconds since 2001-01-01.
KEPT_HEADERS = ("x-request-id", "openai-processing-ms", "openai-version", "cf-ray",
                "x-envoy-upstream-service-time", "server-timing")
KEPT_PREFIXES = ("x-ratelimit-", "x-codex-")


def oko_signin_auth(min_seconds=600):
    data = json.loads(OKO_ACCOUNTS.read_text())
    account = next((a for a in data.get("accounts", []) if a.get("clientID") == data.get("activeID")), None)
    tokens = (account or {}).get("tokens")
    if not tokens:
        raise SystemExit("Oko has no signed-in account")
    if "chatgpt.tokens.use.direct" not in tokens.get("scopes", []):
        raise SystemExit("Oko's token lacks the inference scope")
    remaining = tokens["expiresAt"] + APPLE_EPOCH - time.time()
    if not 0 < remaining < 90 * 86400:
        raise SystemExit("Oko's access token is expired or unreadable; use Oko once so it refreshes, then rerun")
    if remaining < min_seconds:
        raise SystemExit(f"Oko's access token expires within {min_seconds // 60} minutes; use Oko once so it refreshes, then rerun")
    return {"Authorization": "Bearer " + tokens["access"]}, {"token_valid_for_minutes": int(remaining // 60)}


def api_key_auth():
    for line in ENV_FILE.read_text().splitlines():
        line = line.strip().removeprefix("export ").strip()
        if line.startswith("OPENAI_API_KEY="):
            value = line.split("=", 1)[1].split(" #", 1)[0].strip().strip("'\"")
            if value:
                return {"Authorization": "Bearer " + value}, {}
    raise SystemExit("OPENAI_API_KEY not found in " + str(ENV_FILE))


ROUTES = {"oko-signin": oko_signin_auth, "api-key": api_key_auth}


OPAQUE_HEADERS = ("x-codex-turn-state",)  # Server session state: record its size only.


def kept_headers(headers):
    return {k: (f"<opaque, {len(v)} chars>" if k in OPAQUE_HEADERS else v)
            for k, v in headers.items() if k in KEPT_HEADERS or k.startswith(KEPT_PREFIXES)}


def request_body(model, effort, prompt):
    return {"model": model,
            "input": [{"type": "message", "role": "user", "content": [{"type": "input_text", "text": prompt}]}],
            "reasoning": {"effort": effort}, "store": False, "stream": True}


def error_summary(raw):
    try:
        error = json.loads(raw).get("error") or {}
        return {k: str(error.get(k))[:200] for k in ("code", "type", "message") if error.get(k)}
    except (ValueError, AttributeError):
        return {"body_bytes": len(raw)}


async def trial(client, url, auth, body, index):
    result = {"trial": index, "started_at": datetime.datetime.now(datetime.UTC).isoformat(timespec="milliseconds")}
    transport = {}
    start = time.perf_counter()

    def ms():
        return round((time.perf_counter() - start) * 1000, 1)

    async def trace(name, info):
        transport.setdefault(name, ms())

    text = []
    async with client.stream("POST", url, json=body, headers=auth,
                             extensions={"trace": trace}) as response:
        result.update(headers_ms=ms(), http_status=response.status_code, http_version=response.http_version,
                      response_headers=kept_headers(response.headers))
        if response.status_code != 200:
            result["error"] = error_summary(await response.aread())
            return result
        async for line in response.aiter_lines():
            if not line.startswith("data:") or line[5:].strip() in ("", "[DONE]"):
                continue
            now = ms()
            event = json.loads(line[5:])
            kind = event.get("type")
            if kind == "response.created":
                result.setdefault("created_ms", now)
            elif kind in ("response.output_item.added", "response.output_item.done"):
                item_type = event.get("item", {}).get("type")
                result.setdefault("item_events", []).append([now, kind.rsplit(".", 1)[1], item_type])
                if kind.endswith("added"):
                    result.setdefault("first_item_ms", now)
                    result.setdefault("item_types", []).append(item_type)
            elif kind == "response.output_text.delta":
                result.setdefault("first_text_ms", now)
                text.append(event.get("delta", ""))
                result.setdefault("deltas", []).append([now, len(event.get("delta", ""))])
            elif kind in ("response.completed", "response.failed", "response.incomplete", "error"):
                final = event.get("response") or {}
                result.update(completion_ms=now, terminal_event=kind, model_returned=final.get("model"),
                              service_tier_returned=final.get("service_tier"),
                              effort_returned=(final.get("reasoning") or {}).get("effort"), usage=final.get("usage"))
                if isinstance(final.get("error") or event.get("error"), dict):
                    result["error"] = error_summary(json.dumps({"error": final.get("error") or event.get("error")}))
                break
    result.update(text="".join(text), new_connection="connection.connect_tcp.started" in transport,
                  transport_ms=transport)
    deltas = result.get("deltas", [])
    if len(deltas) > 1:  # Gradual arrival means streaming; one late burst means the text was held back.
        gaps = [b[0] - a[0] for a, b in zip(deltas, deltas[1:])]
        result["text_stream"] = {"chunks": len(deltas), "span_ms": round(deltas[-1][0] - deltas[0][0], 1),
                                 "max_gap_ms": round(max(gaps), 1),
                                 "median_gap_ms": round(statistics.median(gaps), 1)}
    return result


def summarize(trials):
    ok = [t for t in trials if t.get("terminal_event") == "response.completed"]
    summary = {"completed": len(ok), "of": len(trials)}
    for key in ("headers_ms", "created_ms", "first_item_ms", "first_text_ms", "completion_ms"):
        values = [t[key] for t in ok if key in t]
        if values:
            summary[key] = {"median": round(statistics.median(values)), "min": round(min(values)),
                            "max": round(max(values))}
    usage = [t.get("usage") or {} for t in ok]
    summary["reasoning_tokens"] = [(u.get("output_tokens_details") or {}).get("reasoning_tokens") for u in usage]
    summary["cached_tokens"] = [(u.get("input_tokens_details") or {}).get("cached_tokens") for u in usage]
    summary["input_tokens"] = [u.get("input_tokens") for u in usage]
    return summary


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("route", choices=ROUTES)
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--model", default="gpt-6-sol")
    parser.add_argument("--effort", default="medium")
    parser.add_argument("--prompt", default="Hi!")
    parser.add_argument("--gap", type=float, default=1.0, help="seconds between trials")
    args = parser.parse_args()

    auth, auth_notes = ROUTES[args.route]()
    stamp = datetime.datetime.now(datetime.UTC).strftime("%Y%m%dT%H%M%SZ")
    out = ROOT / "results" / f"{args.route}-{stamp}.json"
    out.parent.mkdir(exist_ok=True)
    report = {"route": args.route, "endpoint": API + "/responses", "client": "httpx HTTP/2, warmed connection",
              "model_requested": args.model, "effort_requested": args.effort, "prompt": args.prompt,
              "runs_requested": args.runs, **auth_notes, "trials": []}
    body = request_body(args.model, args.effort, args.prompt)
    context = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    async with httpx.AsyncClient(verify=context, http2=True, trust_env=False, follow_redirects=False,
                                 timeout=httpx.Timeout(120, connect=15)) as client:
        start = time.perf_counter()
        warm = await client.get(API + "/models", headers={**auth, "Accept": "application/json"})
        report["warmup"] = {"status": warm.status_code, "ms": round((time.perf_counter() - start) * 1000),
                            "http_version": warm.http_version}
        if warm.status_code == 200:
            listing = warm.json()
            items = listing.get("data") or listing.get("models") or []
            ids = sorted(str(m.get("id") or m.get("slug")) for m in items if isinstance(m, dict))
            report["warmup"]["model_available"] = args.model in ids
            report["warmup"]["models"] = ids if args.route == "oko-signin" else [i for i in ids if i.startswith("gpt-6")]
        print(json.dumps({"route": args.route, **auth_notes, "warmup": {k: v for k, v in report["warmup"].items()
                                                                        if k != "models"}}), flush=True)
        for index in range(1, args.runs + 1):
            result = await trial(client, API + "/responses", auth, body, index)
            report["trials"].append(result)
            out.write_text(json.dumps(report, indent=2) + "\n")
            usage = result.get("usage") or {}
            print(json.dumps({**{k: result.get(k) for k in ("trial", "http_status", "headers_ms", "created_ms",
                                                            "first_text_ms", "completion_ms", "model_returned",
                                                            "error", "text_stream")},
                              "output_tokens": usage.get("output_tokens"),
                              "reasoning_tokens": (usage.get("output_tokens_details") or {}).get("reasoning_tokens")}),
                  flush=True)
            if result.get("terminal_event") != "response.completed":
                break
            await asyncio.sleep(args.gap)
    report["summary"] = summarize(report["trials"])
    out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report["summary"]), flush=True)
    print("saved", out.relative_to(ROOT.parent.parent), flush=True)


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
