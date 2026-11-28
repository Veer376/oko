#!/usr/bin/env python3
"""Draws the made-up window each task is sent with, 1280 × 800, as screens/<task id>.png.

    python3 evals/dictation-intent/screens/render.py          (every task)
    python3 evals/dictation-intent/screens/render.py 19 47    (some)

tasks.json, heldout.json ──► one HTML page per task (chat, mail, slack, notes or search) ──► headless Chrome ──► PNG
The field shows the task's field text with the caret at its end, or the selection highlighted.
"""
from __future__ import annotations

import html
import json
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
TASK_FILES = [HERE.parent / "tasks.json", HERE.parent / "heldout.json"]
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

BASE = """
* { box-sizing: border-box; margin: 0; }
body { width: 1280px; height: 800px; font: 15px -apple-system, "Helvetica Neue", Arial, sans-serif; color: #1d1d1f; background: #ececec; }
.window { position: absolute; inset: 0; background: #fff; display: flex; flex-direction: column; }
.titlebar { height: 38px; background: #f3f3f3; border-bottom: 1px solid #ddd; display: flex; align-items: center; padding: 0 14px; gap: 8px; }
.dot { width: 12px; height: 12px; border-radius: 50%; }
.titlebar .name { flex: 1; text-align: center; font-weight: 600; font-size: 13px; color: #555; margin-right: 52px; }
.field { white-space: pre-wrap; }
.caret { display: inline-block; width: 2px; height: 1.15em; background: #0a84ff; vertical-align: text-bottom; }
.sel { background: #b3d7ff; }
.placeholder { color: #aaa; }
"""


def field_html(task: dict, placeholder: str) -> str:
    text, selected = task["field"], task.get("selected")
    if selected and selected in text:
        i = text.index(selected)
        return html.escape(text[:i]) + f'<span class="sel">{html.escape(selected)}</span>' + html.escape(text[i + len(selected):])
    if not text:
        return f'<span class="caret"></span><span class="placeholder">{html.escape(placeholder)}</span>'
    return html.escape(text) + '<span class="caret"></span>'


def titlebar(name: str) -> str:
    dots = "".join(f'<span class="dot" style="background:{c}"></span>' for c in ("#ff5f57", "#febc2e", "#28c840"))
    return f'<div class="titlebar">{dots}<span class="name">{html.escape(name)}</span></div>'


def chat(task: dict) -> str:
    bubbles = "".join(
        f'<div class="b {"me" if who == "me" else "them"}">{html.escape(text)}</div>' for who, text in task.get("thread", []))
    css = """
    .side { width: 280px; background: #f7f7f7; border-right: 1px solid #e3e3e3; padding: 16px; }
    .side .row { padding: 10px; border-radius: 8px; margin-bottom: 4px; color: #666; } .side .on { background: #0a84ff; color: #fff; }
    .main { flex: 1; display: flex; flex-direction: column; }
    .head { height: 64px; border-bottom: 1px solid #eee; display: flex; align-items: center; padding: 0 22px; font-weight: 600; font-size: 17px; }
    .log { flex: 1; padding: 24px; display: flex; flex-direction: column; justify-content: flex-end; gap: 8px; }
    .b { max-width: 60%; padding: 10px 14px; border-radius: 18px; line-height: 1.35; }
    .them { background: #e9e9eb; align-self: flex-start; } .me { background: #0a84ff; color: #fff; align-self: flex-end; }
    .composer { margin: 0 22px 22px; border: 1px solid #ccc; border-radius: 20px; padding: 10px 16px; min-height: 42px; line-height: 1.35; }
    """
    others = ["Mom", "Work group", "Dentist"]
    rows = f'<div class="row on">{html.escape(task["title"])}</div>' + "".join(f'<div class="row">{o}</div>' for o in others)
    body = (f'<div style="display:flex;flex:1"><div class="side">{rows}</div><div class="main">'
            f'<div class="head">{html.escape(task["title"])}</div><div class="log">{bubbles}</div>'
            f'<div class="composer field">{field_html(task, task["app"] + " message")}</div></div></div>')
    return page(task["app"], css, body)


def slack(task: dict) -> str:
    msgs = "".join(
        f'<div class="m"><div class="av">{html.escape(who[:1])}</div><div><b>{html.escape(who)}</b>'
        f'<span class="t">10:42</span><div>{html.escape(text)}</div></div></div>' for who, text in task.get("thread", []))
    channel = task.get("channel", "general")
    label = channel if " " in channel or channel[:1].isupper() else "#" + channel
    css = """
    .side { width: 250px; background: #3f0e40; color: #cfc3cf; padding: 16px; } .side .ws { color: #fff; font-weight: 700; margin-bottom: 18px; }
    .side .row { padding: 5px 8px; border-radius: 6px; } .side .on { background: #1164a3; color: #fff; }
    .main { flex: 1; display: flex; flex-direction: column; }
    .head { height: 56px; border-bottom: 1px solid #eee; display: flex; align-items: center; padding: 0 20px; font-weight: 700; font-size: 17px; }
    .log { flex: 1; padding: 20px; display: flex; flex-direction: column; justify-content: flex-end; gap: 14px; }
    .m { display: flex; gap: 10px; line-height: 1.4; } .av { width: 36px; height: 36px; border-radius: 6px; background: #e8912d; color: #fff; display: grid; place-items: center; font-weight: 700; }
    .t { color: #999; font-size: 12px; margin-left: 8px; }
    .composer { margin: 0 20px 20px; border: 1px solid #bbb; border-radius: 8px; padding: 12px 14px; min-height: 64px; line-height: 1.4; }
    """
    rows = "".join(f'<div class="row{" on" if r == label else ""}">{html.escape(r)}</div>'
                   for r in dict.fromkeys([label, "#general", "#random", "#mobile"]))
    body = (f'<div style="display:flex;flex:1"><div class="side"><div class="ws">Acme</div>{rows}</div><div class="main">'
            f'<div class="head">{html.escape(label)}</div><div class="log">{msgs}</div>'
            f'<div class="composer field">{field_html(task, "Message " + label)}</div></div></div>')
    return page("Slack", css, body)


def mail(task: dict) -> str:
    css = """
    .bar { height: 46px; border-bottom: 1px solid #e5e5e5; display: flex; align-items: center; gap: 18px; padding: 0 18px; color: #555; }
    .send { background: #0a84ff; color: #fff; padding: 5px 14px; border-radius: 6px; }
    .row { border-bottom: 1px solid #eee; padding: 12px 24px; } .row span { color: #888; margin-right: 10px; }
    .bodyf { flex: 1; padding: 22px 24px; line-height: 1.5; font-size: 15px; }
    """
    body = (f'<div class="bar"><span class="send">Send</span><span>Attach</span><span>Format</span></div>'
            f'<div class="row"><span>To:</span>{html.escape(task.get("to", ""))}</div>'
            f'<div class="row"><span>Subject:</span>{html.escape(task.get("subject", ""))}</div>'
            f'<div class="bodyf field">{field_html(task, "")}</div>')
    return page(task.get("subject") or "New Message", css, body)


def notes(task: dict) -> str:
    css = """
    .side { width: 260px; background: #f6f5f1; border-right: 1px solid #e3e1da; padding: 14px; }
    .side .row { padding: 10px; border-radius: 6px; margin-bottom: 4px; color: #666; } .side .on { background: #f7d774; color: #1d1d1f; }
    .doc { flex: 1; padding: 34px 48px; line-height: 1.5; font-size: 16px; }
    .doc h1 { font-size: 24px; margin-bottom: 14px; }
    """
    rows = f'<div class="row on">{html.escape(task["title"])}</div>' + "".join(
        f'<div class="row">{r}</div>' for r in ("Packing list", "Books to read", "Meeting notes"))
    body = (f'<div style="display:flex;flex:1"><div class="side">{rows}</div>'
            f'<div class="doc"><h1>{html.escape(task["title"])}</h1><div class="field">{field_html(task, "")}</div></div></div>')
    return page("Notes", css, body)


def search(task: dict) -> str:
    css = """
    .tabs { height: 40px; background: #dee1e6; display: flex; align-items: flex-end; padding-left: 80px; }
    .tab { background: #fff; padding: 9px 18px; border-radius: 8px 8px 0 0; font-size: 13px; }
    .url { height: 40px; border-bottom: 1px solid #ddd; display: flex; align-items: center; padding: 0 16px; }
    .url div { flex: 1; background: #f1f3f4; border-radius: 16px; padding: 6px 14px; color: #555; font-size: 13px; }
    .home { flex: 1; display: flex; flex-direction: column; align-items: center; padding-top: 170px; }
    .logo { font-size: 64px; font-weight: 600; letter-spacing: -2px; color: #4285f4; margin-bottom: 28px; }
    .box { width: 600px; border: 1px solid #dfe1e5; border-radius: 24px; padding: 12px 22px; box-shadow: 0 1px 6px rgba(32,33,36,.18); font-size: 16px; }
    """
    body = (f'<div class="tabs"><div class="tab">Google</div></div><div class="url"><div>google.com</div></div>'
            f'<div class="home"><div class="logo">Google</div><div class="box field">{field_html(task, "Search Google or type a URL")}</div></div>')
    return page("Google", css, body)


def page(name: str, css: str, body: str) -> str:
    return (f"<!doctype html><html><head><meta charset='utf-8'><style>{BASE}{css}</style></head>"
            f"<body><div class='window'>{titlebar(name)}{body}</div></body></html>")


DRAW = {"chat": chat, "slack": slack, "mail": mail, "notes": notes, "search": search}


def main() -> int:
    tasks = [t for f in TASK_FILES if f.is_file() for t in json.loads(f.read_text(encoding="utf-8"))["tasks"]]
    wanted = set(sys.argv[1:])
    with tempfile.TemporaryDirectory() as tmp:
        for task in tasks:
            if wanted and task["id"] not in wanted:
                continue
            page_path = Path(tmp) / f"{task['id']}.html"
            page_path.write_text(DRAW[task["screen"]](task), encoding="utf-8")
            out = HERE / f"{task['id']}.png"
            subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                            f"--user-data-dir={tmp}/profile", "--window-size=1280,800", f"--screenshot={out}", page_path.as_uri()],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            print(out.name)
    return 0


if __name__ == "__main__":
    sys.exit(main())
