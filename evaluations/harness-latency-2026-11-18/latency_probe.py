#!/usr/bin/env python3
"""Split the wait before OpenAI starts replying into network, credential check, request check and model work.

Each round visits every route on its own warmed HTTP/2 connection and times four requests:
  open     GET models without credentials      network and OpenAI's front door only
  auth     GET models with credentials         adds the credential check
  invalid  POST responses with a bad effort    adds the request check, but no model work
  hi       POST responses with "Hi!"           everything up to response.created, then the answer

Credentials are read, never printed, stored or refreshed.
"""
import argparse
import asyncio
import base64
import datetime
import json
from pathlib import Path
import ssl
import statistics
import time

import httpx
import truststore

import route_benchmark as rb

ROOT = Path(__file__).resolve().parent
CODEX_AUTH = Path.home() / "Library/Application Support/MacVoiceCompanion/Codex/auth.json"


def codex_token_auth():
    data = json.loads(CODEX_AUTH.read_text())
    tokens = data.get("tokens") or {}
    part = tokens["access_token"].split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))
    if data.get("auth_mode") != "chatgpt" or claims.get("exp", 0) < time.time() + 300:
        raise SystemExit("Codex login token missing or expiring; open Oko in Codex mode so it refreshes")
    return {"Authorization": "Bearer " + tokens["access_token"], "ChatGPT-Account-ID": tokens["account_id"]}


# route: (base URL, credential reader, query for GET models)
ROUTES = {
    "oko-signin": ("https://api.openai.com/v1", lambda: rb.oko_signin_auth(min_seconds=180)[0], {}),
    "api-key": ("https://api.openai.com/v1", lambda: rb.api_key_auth()[0], {}),
    "codex-token": ("https://chatgpt.com/backend-api/codex", codex_token_auth, {"client_version": "0.157.0"}),
}


async def timed(client, method, url, **kwargs):
    start = time.perf_counter()
    async with client.stream(method, url, **kwargs) as response:
        headers_ms = round((time.perf_counter() - start) * 1000, 1)
        raw = await response.aread()
    result = {"status": response.status_code, "headers_ms": headers_ms,
              "processing_ms": response.headers.get("openai-processing-ms"),
              "pop": response.headers.get("cf-ray", "")[-3:]}
    if response.status_code >= 400:
        result["error"] = rb.error_summary(raw).get("code") or rb.error_summary(raw).get("type")
    return result


async def warm(client, base, query):
    transport = {}

    async def trace(name, info):
        transport.setdefault(name, time.perf_counter())

    start = time.perf_counter()
    await client.get(base + "/models", params=query, extensions={"trace": trace})

    def span(name):
        a, b = transport.get(f"connection.{name}.started"), transport.get(f"connection.{name}.complete")
        return round((b - a) * 1000, 1) if a and b else None

    return {"tcp_connect_ms": span("connect_tcp"), "tls_ms": span("start_tls"),
            "first_request_ms": round((time.perf_counter() - start) * 1000, 1)}


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--routes", default="oko-signin,api-key,codex-token")
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--model", default="gpt-6-sol")
    args = parser.parse_args()
    names = args.routes.split(",")
    creds = {name: ROUTES[name][1]() for name in names}
    hi = rb.request_body(args.model, "medium", "Hi!")
    invalid = rb.request_body(args.model, "not-a-real-effort", "Hi!")
    stamp = datetime.datetime.now(datetime.UTC).strftime("%Y%m%dT%H%M%SZ")
    out = ROOT / "results" / f"probe-{stamp}.json"
    report = {"model": args.model, "effort": "medium", "routes": names, "warmup": {}, "rounds": []}
    context = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    clients = {name: httpx.AsyncClient(verify=context, http2=True, trust_env=False, follow_redirects=False,
                                       timeout=httpx.Timeout(120, connect=15)) for name in names}
    try:
        for name in names:
            base, _, query = ROUTES[name]
            report["warmup"][name] = await warm(clients[name], base, query)
        print(json.dumps({"warmup": report["warmup"]}), flush=True)
        for index in range(args.rounds):
            order = names[index % len(names):] + names[:index % len(names)]  # rotate to spread time effects
            round_result = {"round": index + 1, "at": datetime.datetime.now(datetime.UTC).isoformat(timespec="seconds")}
            for name in order:
                base, _, query = ROUTES[name]
                client, auth = clients[name], creds[name]
                probe = {"open": await timed(client, "GET", base + "/models", params=query)}
                await asyncio.sleep(0.5)
                probe["auth"] = await timed(client, "GET", base + "/models", params=query, headers=auth)
                await asyncio.sleep(0.5)
                probe["invalid"] = await timed(client, "POST", base + "/responses", json=invalid,
                                               headers={**auth, "Accept": "text/event-stream"})
                await asyncio.sleep(0.5)
                full = await rb.trial(client, base + "/responses", auth, hi, index + 1)
                probe["hi"] = {k: full.get(k) for k in ("http_status", "headers_ms", "created_ms", "first_text_ms",
                                                        "completion_ms", "model_returned", "error")}
                probe["hi"]["reasoning_tokens"] = ((full.get("usage") or {}).get("output_tokens_details") or {}).get("reasoning_tokens")
                probe["hi"]["safety_buffering"] = full.get("response_headers", {}).get("x-codex-safety-buffering-enabled")
                probe["hi"]["processing_ms"] = full.get("response_headers", {}).get("openai-processing-ms")
                round_result[name] = probe
                print(json.dumps({"round": index + 1, "route": name,
                                  **{k: (v.get("status") or v.get("http_status"), v.get("headers_ms"), v.get("error"))
                                     for k, v in probe.items() if k != "hi"},
                                  "hi": (probe["hi"]["http_status"], probe["hi"]["created_ms"],
                                         probe["hi"]["first_text_ms"], probe["hi"]["error"])}), flush=True)
                await asyncio.sleep(1)
            report["rounds"].append(round_result)
            out.write_text(json.dumps(report, indent=2) + "\n")
    finally:
        for client in clients.values():
            await client.aclose()

    summary = {}
    for name in names:
        rows = [r[name] for r in report["rounds"] if name in r]
        def med(values):
            values = [v for v in values if v is not None]
            return round(statistics.median(values)) if values else None
        summary[name] = {
            "open_ms": med([r["open"]["headers_ms"] for r in rows]),
            "auth_ms": med([r["auth"]["headers_ms"] for r in rows if r["auth"]["status"] == 200]),
            "invalid_ms": med([r["invalid"]["headers_ms"] for r in rows]),
            "invalid_status": sorted({(r["invalid"]["status"], r["invalid"].get("error")) for r in rows}),
            "hi_created_ms": med([r["hi"]["created_ms"] for r in rows]),
            "hi_first_text_ms": med([r["hi"]["first_text_ms"] for r in rows]),
            "pop": sorted({r["open"]["pop"] for r in rows}),
        }
    report["summary"] = summary
    out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(summary, indent=1), flush=True)
    print("saved", out.relative_to(ROOT.parent.parent), flush=True)


if __name__ == "__main__":
    asyncio.run(main())
