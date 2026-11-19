#!/usr/bin/env python3
"""How fast can "Hi!" reach its first word on one open Oko sign-in socket?

Opens one wss://api.openai.com/v1/responses socket over IPv4 (the hotspot's IPv6 is broken), times a few
`generate: false` round trips as the network-plus-server floor, then interleaves "Hi!" turns across
model, reasoning effort and service tier settings. Records timings, token counts, the returned tier and
OpenAI's own timing event, and no credentials. Tokens are never refreshed (Oko owns rotation).
"""
import argparse
import asyncio
import datetime
import json
from pathlib import Path
import socket
import ssl
import statistics
import time

import truststore
from websockets.asyncio.client import connect

import route_benchmark as rb

ROOT = Path(__file__).resolve().parent
WS_URL = "wss://api.openai.com/v1/responses"
CONFIGS = {  # name: (model, effort, service tier)
    "sol medium": ("gpt-6-sol", "medium", None),
    "sol none": ("gpt-6-sol", "none", None),
    "luna none": ("gpt-6-luna", "none", None),
    "6.1-sol low": ("gpt-6.1-sol", "low", None),
    "6.1-sol low ultrafast": ("gpt-6.1-sol", "low", "ultrafast"),
}
MESSAGE = [{"type": "message", "role": "user", "content": [{"type": "input_text", "text": "Hi!"}]}]


def numbers(value, prefix=""):
    """Flatten the numeric fields of a server timing event; drop everything else."""
    if isinstance(value, dict):
        out = {}
        for key, item in value.items():
            out.update(numbers(item, f"{prefix}{key}."))
        return out
    return {prefix[:-1]: value} if isinstance(value, (int, float)) and not isinstance(value, bool) else {}


async def turn(ws, payload):
    start = time.perf_counter()

    def ms():
        return round((time.perf_counter() - start) * 1000, 1)

    await ws.send(json.dumps(payload))
    row = {}
    while True:
        event = json.loads(await ws.recv())
        kind = event.get("type", "")
        if kind == "response.created":
            row.setdefault("created_ms", ms())
        elif kind == "response.output_text.delta" and event.get("delta"):
            row.setdefault("first_text_ms", ms())
        elif "timing" in kind:
            row["server_timing"] = numbers({k: v for k, v in event.items() if k != "type"})
        elif kind in ("response.completed", "response.failed", "response.incomplete", "error"):
            final = event.get("response") or {}
            usage = final.get("usage") or {}
            row.update(completion_ms=ms(), terminal_event=kind, model_returned=final.get("model"),
                       service_tier_returned=final.get("service_tier"),
                       effort_returned=(final.get("reasoning") or {}).get("effort"),
                       input_tokens=usage.get("input_tokens"), output_tokens=usage.get("output_tokens"),
                       reasoning_tokens=(usage.get("output_tokens_details") or {}).get("reasoning_tokens"))
            if kind != "response.completed":
                error = event.get("error") or final.get("error") or {}
                row["error"] = {k: str(error.get(k))[:200] for k in ("code", "type", "message") if error.get(k)}
            # The timing event may follow the terminal event; give it a moment.
            try:
                while "server_timing" not in row:
                    extra = json.loads(await asyncio.wait_for(ws.recv(), 0.3))
                    if "timing" in extra.get("type", ""):
                        row["server_timing"] = numbers({k: v for k, v in extra.items() if k != "type"})
            except asyncio.TimeoutError:
                pass
            return row


def spread(values):
    values = [v for v in values if v is not None]
    if not values:
        return None
    return {"median": round(statistics.median(values)), "min": round(min(values)), "max": round(max(values))}


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rounds", type=int, default=4)
    parser.add_argument("--gap", type=float, default=1.5)
    args = parser.parse_args()
    auth, notes = rb.oko_signin_auth(min_seconds=240)
    stamp = datetime.datetime.now(datetime.UTC).strftime("%Y%m%dT%H%M%SZ")
    out = ROOT / "results" / f"speed-oko-signin-{stamp}.json"
    report = {"route": "oko-signin", "transport": "one WebSocket, IPv4", "prompt": "Hi!", **notes,
              "configs": {k: dict(zip(("model", "effort", "service_tier"), v)) for k, v in CONFIGS.items()},
              "floor": [], "turns": []}
    context = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.set_alpn_protocols(["http/1.1"])

    async def open_socket():
        start = time.perf_counter()
        ws = await connect(WS_URL, additional_headers=auth, ssl=context, open_timeout=30, max_size=None,
                           family=socket.AF_INET)
        report.setdefault("open_ms", []).append(round((time.perf_counter() - start) * 1000, 1))
        print(json.dumps({"open_ms": report["open_ms"][-1], **notes}), flush=True)
        return ws

    rejected = set()  # A rejected request makes OpenAI close the socket, so reopen and skip that config.
    ws = await open_socket()
    try:
        for _ in range(3):  # No model work: a round trip to OpenAI plus request setup.
            row = await turn(ws, {"type": "response.create", "model": "gpt-6-sol", "input": [], "store": False,
                                  "generate": False})
            report["floor"].append(row)
            print(json.dumps({"floor": {k: row.get(k) for k in ("completion_ms", "terminal_event", "error")}}),
                  flush=True)
            await asyncio.sleep(0.5)
        names = list(CONFIGS)
        for round_index in range(args.rounds):
            order = names[round_index % len(names):] + names[:round_index % len(names)]
            for name in order:
                if name in rejected:
                    continue
                model, effort, tier = CONFIGS[name]
                payload = {"type": "response.create", "model": model, "input": MESSAGE,
                           "reasoning": {"effort": effort}, "store": False}
                if tier:
                    payload["service_tier"] = tier
                row = {"config": name, "round": round_index + 1, **await turn(ws, payload)}
                report["turns"].append(row)
                out.parent.mkdir(exist_ok=True)
                out.write_text(json.dumps(report, indent=2) + "\n")
                print(json.dumps({k: row.get(k) for k in ("config", "round", "created_ms", "first_text_ms",
                                                          "completion_ms", "service_tier_returned",
                                                          "reasoning_tokens", "error")}), flush=True)
                if row.get("error"):
                    rejected.add(name)
                    await ws.close()
                    ws = await open_socket()
                await asyncio.sleep(args.gap)
    finally:
        await ws.close()
    report["summary"] = {
        "floor_ms": spread([r.get("completion_ms") for r in report["floor"]]),
        **{name: {"first_text_ms": spread([r.get("first_text_ms") for r in report["turns"] if r["config"] == name]),
                  "created_ms": spread([r.get("created_ms") for r in report["turns"] if r["config"] == name]),
                  "pre_inference_ms": spread([(r.get("server_timing") or {}).get("pre_inference_ms")
                                              for r in report["turns"] if r["config"] == name]),
                  "tiers_returned": sorted({str(r.get("service_tier_returned")) for r in report["turns"]
                                            if r["config"] == name}),
                  "errors": [r["error"] for r in report["turns"] if r["config"] == name and r.get("error")]}
           for name in CONFIGS}}
    out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report["summary"], indent=1), flush=True)
    print("saved", out.relative_to(ROOT.parent.parent), flush=True)


if __name__ == "__main__":
    asyncio.run(main())
