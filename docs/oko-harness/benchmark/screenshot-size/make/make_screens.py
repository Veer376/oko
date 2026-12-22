#!/usr/bin/env python3
"""Makes the screens the model is asked about, and writes down where everything on them is.

    make_screens.py <folder> [--only article,mail]
        <folder>/png/<screen>.png     the screen at its own pixels (2560 x 1664 for this MacBook Air)
        <folder>/screens.json         app, title, size, and six questions per screen with the answer or the target

Twenty layouts, every other one dark. The same seeds give the same screens every time.
"""

import argparse
import json
from pathlib import Path
import random
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import desktop
import layouts_a
import layouts_b
import photos
from chrome import Chrome

LAYOUTS = {**layouts_a.ALL, **layouts_b.ALL}
ICON = {"Safari": "Safari", "Xcode": "Xcode", "Numbers": "Numbers", "Mail": "Mail", "Messages": "Messages", "Calendar": "Calendar",
        "System Settings": "System Settings", "Finder": "Finder", "Terminal": "Terminal", "Maps": "Maps", "Chrome": "Chrome", "Preview": "Preview",
        "Keynote": "Keynote", "Music": "Music", "Freeform": "Freeform", "Reminders": "Reminders"}
PAPERS = ["coast", "ridge-dusk", "headland", "coast-dusk", "path", "ridge", "rocks", "ridge-desert", "ridge-snow", "path-autumn", "headland-warm", "lake", "rocks-grey"]
SCREENS = {  # name: (points wide, points high, pixels per point)
    "air": (1280, 832, 2), "5k": (2560, 1440, 2), "wide": (3440, 1440, 1)}


def content(layout, dark, art, seed, prefix=""):
    c = desktop.Content(seed=seed, dark=dark, photos=art[0], icons=art[1], prefix=prefix)
    return c


def strip_windows(rng, art, dark, leave_out, count):
    """What waits in Stage Manager's strip: other layouts, with content of their own."""
    names = rng.sample([n for n in LAYOUTS if n not in leave_out and n != "crowded"], count)
    windows = []
    for name in names:
        c = content(name, dark, art, rng.randint(10_000, 99_999), "strip-")
        w, h = 1040, 700
        window = LAYOUTS[name](c, w, h)
        windows.append((ICON.get(window.app, "Safari"), window.html, w, h))
    return windows


def air(name, dark, art, index):
    width, height, _ = SCREENS["air"]
    c = content(name, dark, art, 100 + index * 2 + dark, "")
    rng = random.Random(c.seed + 7)
    paper = PAPERS[(index * 2 + dark * 5) % len(PAPERS)]
    if name == "crowded":
        window, body, running = layouts_b.crowded(c, width, height)
    else:
        w, h = rng.randint(1066, 1104), rng.randint(706, 722)
        x, y = width - w - rng.randint(8, 18), rng.randint(36, 44)
        window = LAYOUTS[name](c, w, h)
        others = strip_windows(rng, art, dark, {name}, 4)
        behind = desktop.unmarked((desktop.note if rng.random() < .5 else desktop.shell)(c, (x - 14, y + 26, 520, h - 6)))
        glass = " glass" if name in ("terminal", "music") else ""
        body = desktop.stage_strip(c, others, height, None) + behind + desktop.frame(window.html, (x, y, w, h), True, glass)
        running = {ICON.get(window.app, "Safari")} | {o[0] for o in others}
    clock = f"Tue 22 Dec  {rng.randint(8, 22):02d}:{rng.randint(0, 59):02d}"
    return c, window, desktop.page(c, window, (width, height), paper, body, clock, rng.randint(21, 98), running)


def large(kind, number, art):
    """Two apps side by side on a big display, three questions about each."""
    width, height, _ = SCREENS[kind]
    rng = random.Random({"5k": 5000, "wide": 3400}[kind] + number)
    dark = bool(number % 2)
    pairs = [("mail", "spreadsheet"), ("editor", "terminal"), ("article", "calendar"), ("finder", "dashboard"), ("chat", "pdf"), ("shop", "settings"), ("design", "tabs"), ("map", "form")]
    pair = pairs[(number + (4 if kind == "wide" else 0)) % len(pairs)]
    keep = [("r1", "p1", "p2"), ("r2", "r3", "p3")]
    top, bottom, left = 44, 84, 190
    room = width - left - 20
    boxes = [(left, top, int(room * .5) - 8, height - top - bottom), (left + int(room * .5) + 8, top, int(room * .5) - 8, height - top - bottom)]
    body, questions, windows, first = "", [], [], None
    for position, (name, box) in enumerate(zip(pair, boxes)):
        c = content(name, dark, art, rng.randint(1000, 9999), f"w{position}-")
        window = LAYOUTS[name](c, box[2], box[3])
        c.menu_target = ""
        wanted = [q for q in c.questions if q["id"].split("-")[1] in keep[position]]
        menu_words = ("menu", "menu bar")
        wanted = [q for q in wanted if not any(q["ask"].rstrip(".").endswith(word) for word in menu_words)]
        if len(wanted) < 3:
            wanted += [q for q in c.questions if q not in wanted and not any(q["ask"].rstrip(".").endswith(word) for word in menu_words)][:3 - len(wanted)]
        for q in wanted: q["ask"] = f"In the {window.app} window: " + q["ask"][0].lower() + q["ask"][1:]
        questions += wanted
        body += desktop.frame(window.html, box, position == 0)
        windows.append(window)
        first = first or c
    others = strip_windows(rng, art, dark, set(pair), 5)
    first.questions = questions
    running = {ICON.get(w.app, "Safari") for w in windows} | {o[0] for o in others}
    body = desktop.stage_strip(first, others, height, None) + body
    return first, windows[0], desktop.page(first, windows[0], (width, height), PAPERS[number % len(PAPERS)], body, "Tue 22 Dec  14:06", 100, running)


def check(name, questions, marks, size):
    """A question is only fair if its answer is on the screen once, whole and uncovered."""
    problems = []
    for q in questions:
        mark = marks.get(q["id"])
        if not mark:
            problems.append(f"{q['id']}: not on the page"); continue
        x, y, w, h = mark["box"]
        if mark["twice"]: problems.append(f"{q['id']}: marked twice")
        if mark["hidden"]: problems.append(f"{q['id']}: covered or cut off ({mark['text'][:30]!r})")
        if x < 0 or y < 0 or x + w > size[0] or y + h > size[1]: problems.append(f"{q['id']}: outside the screen")
        q.update(box=mark["box"])
        if q["kind"] == "read":
            q["font"] = mark["font"]
            plain = lambda t: "".join(ch for ch in t.lower() if ch not in ", ")
            if not any(plain(a) in plain(mark["text"]) for a in q["accept"]): problems.append(f"{q['id']}: {q['accept'][0]!r} is not in {mark['text']!r}")
            if not 9 <= mark["font"] <= 13: problems.append(f"{q['id']}: {mark['font']} pt text")
        else:
            q["beside"] = [b for b in mark["beside"] if b[2] > 0 and b[3] > 0]
            if q["size"] == "small" and not (14 <= min(w, h) and max(w, h) <= 24): problems.append(f"{q['id']}: small target is {w} x {h}")
            if q["size"] == "normal" and not (w >= 40 and h >= 20): problems.append(f"{q['id']}: normal target is {w} x {h}")
    return [f"{name} {p}" for p in problems]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--only", default="")
    parser.add_argument("--large", action="store_true", help="the 5K and ultrawide screens instead")
    args = parser.parse_args()
    folder = args.folder.resolve()
    for sub in ("png", "html", "icons"): (folder / sub).mkdir(parents=True, exist_ok=True)
    if not list((folder / "icons").glob("*.png")):
        subprocess.run(["osascript", "-l", "JavaScript", str(desktop.HERE / "app_icons.js"), str(folder / "icons")], check=True, stdout=subprocess.DEVNULL)
    art = photos.build(folder / "photos"), {p.stem: p.as_uri() for p in (folder / "icons").glob("*.png")}
    jobs = []
    if args.large:
        for kind in ("5k", "wide"):
            for number in range(4): jobs.append((f"{kind}-{number + 1}", kind, lambda k=kind, n=number: large(k, n, art), "large"))
    else:
        for index, name in enumerate(LAYOUTS):
            jobs.append((name, "air", lambda n=name, d=bool(index % 2), i=index: air(n, d, art, i), name))
    wanted = set(filter(None, args.only.split(",")))
    screens, problems = [], []
    with Chrome() as chrome:
        for name, kind, build, layout in jobs:
            if wanted and layout not in wanted and name not in wanted: continue
            width, height, scale = SCREENS[kind]
            c, window, html = build()
            page = folder / "html" / f"{name}.html"
            page.write_text(html)
            marks = chrome.render(page, folder / "png" / f"{name}.png", (width, height), scale)
            problems += check(name, c.questions, marks, (width, height))
            if len(c.questions) != 6: problems.append(f"{name}: {len(c.questions)} questions")
            screens.append({"name": name, "layout": layout, "display": kind, "app": window.app, "title": window.title,
                            "points": [width, height], "scale": scale, "questions": c.questions})
    target = folder / ("screens-large.json" if args.large else "screens.json")
    if not wanted: target.write_text(json.dumps(screens, indent=1, ensure_ascii=False) + "\n")
    print(f"{len(screens)} screens, {sum(len(s['questions']) for s in screens)} questions")
    for problem in problems: print("  !", problem)
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
