#!/usr/bin/env python3
"""Compare one persistent Responses WebSocket with plain HTTP requests on the same credential.

Opens one authenticated socket to wss://api.openai.com/v1/responses, optionally warms it with
`response.create` + `generate: false`, then alternates "Hi!" turns between the socket and a warmed
HTTP/2 connection so both see the same moment's server load. Credentials are never printed or refreshed.
"""
import argparse
import asyncio
import datetime
import json
from pathlib import Path
import ssl
import statistics
import time

import httpx
import truststore
from websockets.asyncio.client import connect
from websockets.exceptions import InvalidStatus

import route_benchmark as rb

ROOT = Path(__file__).resolve().parent
WS_URL = "wss://api.openai.com/v1/responses"
HTTP_URL = "https://api.openai.com/v1/responses"
CREDENTIALS = {"oko-signin": lambda: rb.oko_signin_auth(min_seconds=240)[0], "api-key": lambda: rb.api_key_auth()[0]}


async def ws_turn(ws, payload):
    start = time.perf_counter()

    def ms():
        return round((time.perf_counter() - start) * 1000, 1)

    await ws.send(json.dumps(payload))
    result = {"events": []}
    while True:
        event = json.loads(await ws.recv())
        kind = event.get("type")
        if len(result["events"]) < 8:
            result["events"].append([ms(), kind])
        if kind == "response.created":
            result.setdefault("created_ms", ms())
        elif kind == "response.output_text.delta":
            result.setdefault("first_text_ms", ms())
        elif kind in ("response.completed", "response.failed", "response.incomplete", "error"):
            final = event.get("response") or {}
            result.update(completion_ms=ms(), terminal_event=kind, response_id=final.get("id"),
                          model_returned=final.get("model"), service_tier_returned=final.get("service_tier"),
                          usage=final.get("usage"))
            if kind != "response.completed":
                error = event.get("error") or final.get("error") or {}
                result["error"] = {k: str(error.get(k))[:200] for k in ("code", "type", "message") if error.get(k)}
            return result


def median(rows, key):
    values = [r[key] for r in rows if r.get(key) is not None]
    return round(statistics.median(values)) if values else None


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("route", choices=CREDENTIALS)
    parser.add_argument("--turns", type=int, default=5)
    parser.add_argument("--model", default="gpt-6-sol")
    parser.add_argument("--tier", help="optional service_tier, e.g. priority")
    parser.add_argument("--no-warmup", action="store_true")
    args = parser.parse_args()
    auth = CREDENTIALS[args.route]()
    message = [{"type": "message", "role": "user", "content": [{"type": "input_text", "text": "Hi!"}]}]
    extra = {"service_tier": args.tier} if args.tier else {}
    ws_payload = {"type": "response.create", "model": args.model, "input": message,
                  "reasoning": {"effort": "medium"}, "store": False, **extra}
    http_body = {**rb.request_body(args.model, "medium", "Hi!"), **extra}
    stamp = datetime.datetime.now(datetime.UTC).strftime("%Y%m%dT%H%M%SZ")
    out = ROOT / "results" / f"ws-{args.route}{'-' + args.tier if args.tier else ''}-{stamp}.json"
    report = {"route": args.route, "model": args.model, "tier": args.tier or "default", "ws": [], "http": []}
    context = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)

    async with httpx.AsyncClient(verify=context, http2=True, trust_env=False,
                                 timeout=httpx.Timeout(120, connect=15)) as client:
        await client.get("https://api.openai.com/v1/models", headers=auth)  # warm the HTTP connection
        start = time.perf_counter()
        try:
            ws_context = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)  # httpx adds h2 to its context's ALPN;
            ws_context.set_alpn_protocols(["http/1.1"])                    # a WebSocket upgrade needs HTTP/1.1.
            ws = await connect(WS_URL, additional_headers=auth, ssl=ws_context, open_timeout=30, max_size=None)
        except InvalidStatus as error:
            report["handshake"] = {"status": error.response.status_code,
                                   "body": error.response.body.decode(errors="replace")[:300]}
            out.write_text(json.dumps(report, indent=2) + "\n")
            raise SystemExit(f"WebSocket handshake rejected: {report['handshake']}")
        report["handshake_ms"] = round((time.perf_counter() - start) * 1000, 1)
        print(json.dumps({"route": args.route, "tier": report["tier"], "handshake_ms": report["handshake_ms"]}), flush=True)
        async with ws:
            if not args.no_warmup:
                report["warmup"] = await ws_turn(ws, {"type": "response.create", "model": args.model,
                                                      "input": [], "store": False, "generate": False, **extra})
                print(json.dumps({"warmup": {k: report["warmup"].get(k) for k in
                                             ("created_ms", "completion_ms", "terminal_event", "error", "events")}}),
                      flush=True)
                await asyncio.sleep(3)  # about as long as someone speaks a short question
            for index in range(1, args.turns + 1):
                for transport in ("ws", "http") if index % 2 else ("http", "ws"):
                    if transport == "ws":
                        row = await ws_turn(ws, ws_payload)
                    else:
                        row = await rb.trial(client, HTTP_URL, auth, http_body, index)
                    row["turn"] = index
                    report[transport].append(row)
                    print(json.dumps({"turn": index, "via": transport, **{k: row.get(k) for k in (
                        "created_ms", "first_text_ms", "completion_ms", "service_tier_returned", "error")}}),
                          flush=True)
                    await asyncio.sleep(2)
    report["summary"] = {t: {"created_ms": median(report[t], "created_ms"),
                             "first_text_ms": median(report[t], "first_text_ms")} for t in ("ws", "http")}
    out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report["summary"]), flush=True)
    print("saved", out.relative_to(ROOT.parent.parent), flush=True)


if __name__ == "__main__":
    asyncio.run(main())
