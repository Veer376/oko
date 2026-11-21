"""Deterministic direct-driver wire fixture. Never accesses macOS applications."""

import json
import os
from pathlib import Path
import signal
import sys
import time
import base64
import struct
import zlib

root, mode = Path(sys.argv[1]), sys.argv[2]
assert sys.argv[3:] == ["mcp", "--direct"]
with (root / "pids").open("a") as handle:
    handle.write(f"{os.getpid()}\n")
tools = [
    "start_session",
    "end_session",
    "list_apps",
    "get_window_state",
    "click",
    "type_text",
    "select_text",
    "list_windows", "launch_app", "double_click", "right_click", "press_key",
    "hotkey", "scroll", "set_value", "zoom", "verify_state",
]
held = None
snapshot = 0
launched = False


def fixture_png():
    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))
    return base64.b64encode(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 24, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress((b"\0" + b"\x55\xaa\xff" * 32) * 24))
        + chunk(b"IEND", b"")
    ).decode()


def emit(request, result):
    data = json.dumps({"jsonrpc": "2.0", "id": request["id"], "result": result}) + "\n"
    if mode == "fragmented":
        for offset in range(0, len(data), 7):
            sys.stdout.write(data[offset : offset + 7])
            sys.stdout.flush()
    else:
        sys.stdout.write(data)
        sys.stdout.flush()


for line in sys.stdin:
    request = json.loads(line)
    method = request["method"]
    name = request.get("params", {}).get("name", method)
    assert "session" not in request.get("params", {}).get("arguments", {})
    with (root / "calls").open("a") as handle:
        handle.write(name + "\n")
    if mode.startswith("api"):
        with (root / "arguments.jsonl").open("a") as handle:
            handle.write(json.dumps({"name": name, "args": request.get("params", {}).get("arguments", {})}) + "\n")
    if method == "notifications/initialized":
        continue
    if method == "initialize":
        if mode == "stalled-start":
            time.sleep(60)
        emit(
            request,
            {
                "protocolVersion": "2025-06-18",
                "capabilities": {},
                "serverInfo": {
                    "name": "foreign" if mode == "foreign" else "cua-driver",
                    "version": "0.38.0",
                },
            },
        )
    elif method == "tools/list":
        emit(
            request,
            {
                "tools": [
                    {"name": name}
                    for name in tools
                    if not (mode == "missing-fork-tool" and name == "select_text")
                ]
            },
        )
    elif name == "start_session":
        assert request["params"]["arguments"]["capture_scope"] == "window"
        emit(request, {"structuredContent": {"active": True}})
        if mode == "blocked-input":
            time.sleep(60)
    elif name == "end_session":
        emit(
            request,
            {
                "content": [
                    {
                        "type": "text",
                        "text": json.dumps({"active": mode == "bad-cleanup"}),
                    }
                ]
            },
        )
    elif mode.startswith("api") and name == "list_apps":
        emit(request, {"structuredContent": {"apps": [
            {"bundle_id": "com.fixture.editor", "name": "Fixture", "running": True, "pid": 12345},
            {"bundle_id": "com.fixture.second", "name": "Second", "running": True, "pid": 12346},
            {"bundle_id": "com.fixture.closed", "name": "Closed", "running": launched, "pid": 12347 if launched else 0},
        ]}})
    elif mode.startswith("api") and name == "list_windows":
        args = request["params"]["arguments"]
        rows = [(12345, 6789, 3), (12345, 6790, 2), (12346, 6791, 1)]
        if launched and mode != "api-no-window":
            rows.append((12347, 6792, 4))
        emit(request, {"structuredContent": {"windows": [
            {"pid": pid, "window_id": wid, "title": "private-title", "layer": 0, "z_index": z, "is_on_screen": True}
            for pid, wid, z in rows if args.get("pid", pid) == pid
        ]}})
    elif mode.startswith("api") and name == "launch_app":
        assert request["params"]["arguments"] == {"bundle_id": "com.fixture.closed"}
        if mode == "api-launch-blocked":
            time.sleep(60)
        launched = True
        emit(request, {"structuredContent": {"bundle_id": "com.fixture.closed", "pid": 12347, "launch_state": "ready"}})
    elif mode.startswith("api") and name == "get_window_state":
        if mode == "api-crash-once" and not (root / "read-crashed").exists():
            (root / "read-crashed").touch()
            os._exit(9)
        if mode == "api-read-blocked":
            time.sleep(60)
        args = request["params"]["arguments"]
        snapshot += 1
        sid = f"s{snapshot:08x}"
        elements = [
            {"element_index": 1, "element_token": sid + ":1", "role": "AXButton", "label": "Save", "actions": ["press"]},
            {"element_index": 2, "element_token": sid + ":2", "role": "AXTextArea", "label": "Body", "value": "hello"},
        ]
        if mode == "api-ambiguous":
            elements.append({"element_index": 3, "element_token": sid + ":3", "role": "AXButton", "label": "Save"})
        data = {"pid": args["pid"], "window_id": args["window_id"], "snapshot_id": sid, "elements": elements,
                "tree_markdown": "[1] Save\n[2] Body", "elements_complete": False, "truncated": mode == "api-truncated"}
        if mode == "api-wrong-observation":
            data["pid"] = 987
        if mode == "api-degraded":
            data["degraded_reason"] = "ax_window_unresolved"
        content = []
        if args.get("include_screenshot"):
            data.update(capture_id="private-fixture-capture", screenshot_width=32, screenshot_height=24)
            content = [{"type": "image", "mimeType": "image/png", "data": fixture_png()}]
        emit(request, {"structuredContent": data, "content": content})
    elif mode.startswith("api") and name == "zoom":
        encoded = base64.b64encode(Path(__file__).with_name("native_driver_crop.jpg").read_bytes()).decode()
        emit(request, {"structuredContent": {"width": 2, "height": 2},
                       "content": [{"type": "image", "mimeType": "image/jpeg", "data": encoded}]})
    elif mode.startswith("api") and name == "verify_state":
        if mode == "api-verify-blocked":
            time.sleep(60)
        args = request["params"]["arguments"]
        status = "unknown" if mode == "api-verify-unknown" else "satisfied"
        emit(request, {"structuredContent": {"status": status, "stable": status == "satisfied", "elapsed_ms": 50,
             "samples": args["stable_samples"], "predicates": [
                 {"index": i, "status": status, "unknown_reason": "target_missing" if status == "unknown" else None}
                 for i, _ in enumerate(args["expect"])]}})
    elif mode.startswith("api") and name in ("click", "double_click", "right_click", "type_text", "press_key", "hotkey", "scroll", "set_value", "select_text"):
        args = request["params"]["arguments"]
        assert "scope" not in args and "session" not in args
        assert args.get("delivery_mode", "background") == ("background" if name in ("set_value", "select_text") else "foreground")
        if "x" in args:
            assert name == "click" and args["capture_id"] == "private-fixture-capture"
        if mode == "api-input-blocked":
            time.sleep(60)
        effect = {"api-refused": "refused", "api-partial": "partial", "api-unverified": "unverified"}.get(mode, "confirmed")
        emit(request, {"structuredContent": {"effect": effect, "route": "accessibility", "delivery": {"mode": args.get("delivery_mode", "background")},
                                            "delivered_chars": 0 if effect == "refused" else 3, "code": "fixture", "hint": "Observe the effect."}})
    elif mode.startswith("script") and name == "get_window_state":
        if mode == "script-blocked":
            time.sleep(60)
        args = request["params"]["arguments"]
        assert args["include_screenshot"] is True
        emit(request, {
            "structuredContent": {
                "pid": args["pid"], "window_id": args["window_id"],
                "capture_id": "private-fixture-capture", "screenshot_width": 32, "screenshot_height": 24,
                "elements": [{"value": "private-accessibility-fixture"}],
            },
            "content": [{"type": "image", "mimeType": "image/png", "data": fixture_png()}],
        })
    elif mode.startswith("script") and name == "click":
        args = request["params"]["arguments"]
        assert args["capture_id"] == "private-fixture-capture"
        assert args["delivery_mode"] == "foreground"
        assert args["target"] == {"kind": "window", "pid": 12345, "window_id": 6789}
        if mode == "script-click-blocked":
            time.sleep(60)
        if mode == "script-resized":
            emit(request, {"isError": True, "structuredContent": {"effect": "refused", "code": "capture_frame_mismatch"}})
        elif mode == "script-partial":
            emit(request, {"isError": True, "structuredContent": {"effect": "partial", "route": "synthetic_events", "delivery": {"mode": "foreground"}, "hint": "Some input was delivered."}})
        elif mode == "script-malformed":
            emit(request, {"structuredContent": {"ok": True}})
        else:
            emit(request, {"structuredContent": {"effect": "unverifiable", "route": "synthetic_events", "delivery": {"mode": "foreground"}, "hint": "Observe the requested effect."}})
    elif name == "environment":
        emit(request, {"structuredContent": dict(os.environ)})
    elif name == "die":
        os._exit(9)
    elif name == "malformed":
        print("invalid json", flush=True)
    elif name == "blocked":
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        time.sleep(60)
    elif name in ("first", "second"):
        if held is None:
            held = request
        else:
            print(
                json.dumps(
                    {"jsonrpc": "2.0", "method": "notifications/progress", "params": {}}
                ),
                flush=True,
            )
            emit(request, {"structuredContent": {"name": name}})
            emit(held, {"structuredContent": {"name": held["params"]["name"]}})
            held = None
    elif name == "stderr":
        os.write(2, b"discarded fixture output" * 100000)
        emit(request, {"structuredContent": {"ok": True}})
    else:
        emit(
            request,
            {
                "structuredContent": {
                    "effect": "refused",
                    "route": "fixture",
                    "delivery": {"mode": "background"},
                    "hint": "fixture refusal",
                },
                "isError": True,
            },
        )
