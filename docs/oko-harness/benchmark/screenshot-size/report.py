#!/usr/bin/env python3
"""Tables and the sheet of answers for one results folder: report.py results/<name> [--candidate 1024]

    PRIVATE/results/<name>/answers.jsonl ──► score.py ──► tables.md     counts and intervals, all screens; committed
                                                  ├─► sheet.html    every answer on created screens, to read by hand; committed
                                                  └─► PRIVATE/results/<name>/sheet.html   the same with the real screens
"""

import argparse
import base64
from functools import lru_cache
import html
import io
import json
from pathlib import Path
import statistics

from PIL import Image, ImageDraw

import drop_maths
import plan
import questions
import score

KINDS = (("reading", "kind", "read"), ("pointing", "kind", "point"), ("normal targets", "size", "normal"),
         ("small targets", "size", "small"), ("dense targets", "size", "dense"))


def width(arm):
    """Biggest first. The scaled pictures of the big displays are the biggest."""
    size = arm.split("-")[0]
    return -int(size) if size.isdigit() else -9999


def by_arm(rows):
    order = {}
    for r in rows:
        order.setdefault(r["arm"], []).append(r)
    return sorted(order.items(), key=lambda pair: (width(pair[0]), pair[0]))


def interval(found):
    return "—" if found is None else f"{found['difference']:+.1f} ({found['low']:+.1f} to {found['high']:+.1f})"


def median(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else float("nan")


def accuracy(rows, base="1280-jpeg80"):
    lines = ["| Picture | " + " | ".join(k[0].capitalize() for k in KINDS) + " | Reading against 1280 | Pointing against 1280 | Off the middle, points | Picture tokens | KB sent |",
             "|" + "---|" * (len(KINDS) + 6)]
    for arm, mine in by_arm(rows):
        cells = [arm.replace("-jpeg", " px, JPEG ").replace("-webp", " px, WebP ")]
        for _, field, value in KINDS:
            some = [r for r in mine if r[field] == value]
            cells.append(f"{sum(r['right'] for r in some)} of {len(some)}" if some else "—")
        for kind in ("read", "point"):
            some = [r for r in rows if r["kind"] == kind]
            cells.append("—" if arm == base else interval(score.compare(some, arm, base)))
        offs = sorted(r["off"] for r in mine if r["off"] is not None)
        cells.append(f"{median(offs):.1f} (9 in 10 within {offs[int(len(offs) * 0.9)]:.1f})" if offs else "—")
        size = mine[0]["last"]["picture"]
        cells.append(f"{drop_maths.patches(*size):,}")
        cells.append(f"{median([r['last']['pictureBytes'] * 4 / 3 / 1000 for r in mine]):.0f}")
        lines.append("| " + " | ".join(cells) + " |")
    return "\n".join(lines)


def by_source(rows):
    kinds = sorted({r["source"] for r in rows})
    lines = ["| Picture | " + " | ".join(f"{k}: reading | {k}: pointing" for k in kinds) + " |", "|" + "---|" * (2 * len(kinds) + 1)]
    for arm, mine in by_arm(rows):
        cells = []
        for source in kinds:
            for kind in ("read", "point"):
                some = [r for r in mine if r["source"] == source and r["kind"] == kind]
                cells.append(f"{sum(r['right'] for r in some)} of {len(some)}")
        lines.append(f"| {arm} | " + " | ".join(cells) + " |")
    return "\n".join(lines)


def rule(rows, arm):
    tests = score.verdict(rows, arm)
    lines = [f"**{arm}: {'passes' if all(t[1] for t in tests) else 'fails'}**", ""]
    return "\n".join(lines + [f"- {'✓' if ok else '✗'} {name}: {value:+.1f}" for name, ok, value in tests])


@lru_cache(maxsize=2)
def opened(png):
    return Image.open(png).convert("RGB")


@lru_cache(maxsize=None)
def screens():
    return questions.screens()


CROPS = {}


def crop(row):
    key = (row["screen"], row["question"])
    if key not in CROPS:
        CROPS[key] = cut_out(row)
    return CROPS[key]


def cut_out(row):
    """The place the question is about, cut from the picture the model was sent at 1280, with its target and pointer."""
    screen = screens()[row["screen"]]
    box = row["asked"].get("box")
    if not box:
        return ""
    picture = opened(screen["png"])
    scale = picture.width / screen["points"][0]
    middle, half = (box[0] + box[2] / 2, box[1] + box[3] / 2), (max(170, box[2] / 2 + 30), 60)
    edge = [max(0, middle[0] - half[0]), max(0, middle[1] - half[1]), min(screen["points"][0], middle[0] + half[0]), min(screen["points"][1], middle[1] + half[1])]
    cut = picture.crop([int(v * scale) for v in edge])
    frame = (box[0] - 1 - edge[0], box[1] - 1 - edge[1], box[0] + box[2] + 1 - edge[0], box[1] + box[3] + 1 - edge[1])
    ImageDraw.Draw(cut).rectangle([v * scale for v in frame], outline="#ff2d55", width=2)
    held = io.BytesIO(); cut.save(held, "JPEG", quality=70)
    return f"<img src='data:image/jpeg;base64,{base64.b64encode(held.getvalue()).decode()}' width='{(edge[2] - edge[0]) * 1.4:.0f}'>"


STYLE = """body{font:15px/1.45 -apple-system,sans-serif;max-width:980px;margin:32px auto;padding:0 20px;color:#1d1d1f;background:#fff}
h2{font-size:17px;margin:34px 0 4px}p{margin:4px 0}img{border-radius:8px;border:1px solid #ddd;margin:8px 0}
table{border-collapse:collapse;width:100%}td{padding:5px 8px;border-top:1px solid #e5e5ea;vertical-align:top}
td:first-child{white-space:nowrap;width:170px;color:#6e6e73}.no{background:#fff0f1}.no b{color:#d70015}.yes b{color:#248a3d}
@media(prefers-color-scheme:dark){body{background:#1c1c1e;color:#f2f2f7}td{border-color:#3a3a3c}td:first-child{color:#98989d}.no{background:#3a1c1f}img{border-color:#3a3a3c}}"""


def sheet(rows, title):
    asked = {}
    for r in rows:
        asked.setdefault((r["screen"], r["question"]), []).append(r)
    for key in sorted(asked):  # screen by screen, so each picture is opened once
        crop(asked[key][0])
    order = sorted(asked.items(), key=lambda pair: (sum(r["right"] for r in pair[1]) / len(pair[1]), pair[0]))
    out = [f"<!doctype html><meta charset=utf-8><title>{html.escape(title)}</title><style>{STYLE}</style><h1>{html.escape(title)}</h1>",
           f"<p>{len(order)} questions, {len(rows)} answers. The ones with the most wrong answers come first. The red box is the right place; it was not in the picture that was sent.</p>"]
    for (screen, question), mine in order:
        first = mine[0]["asked"]
        out.append(f"<h2>{html.escape(first['ask'])}</h2><p>{html.escape(screen)} · expected: "
                   f"{html.escape(first['accept'][0]) if first['kind'] == 'read' else 'the pointer in the red box'}</p>{crop(mine[0])}<table>")
        for r in sorted(mine, key=lambda r: (r["step"], width(r["arm"]), r["arm"], r["round"])):
            off = f" · {r['off']:.0f} points from the middle" if r["off"] is not None else ""
            out.append(f"<tr class='{'yes' if r['right'] else 'no'}'><td>{r['step']} · {html.escape(r['arm'])} · {r['round']}</td>"
                       f"<td><b>{'right' if r['right'] else 'wrong'}</b> {html.escape(r['said'][:400])}{off}</td></tr>")
        out.append("</table>")
    return "".join(out)


def timings(results, step):
    """Sent → created → first word, one row per picture. Rounds in which somebody was building are left out."""
    log = questions.raw(results) / "builds.log"
    busy = [t[:16] for t in log.read_text().split()] if log.exists() else []
    arms, dropped = {}, 0
    for line in (questions.raw(results) / "answers.jsonl").read_text().splitlines():
        record = json.loads(line)
        name, _, _, arm, number = record["id"].split("/")
        if name != step or record.get("error") or (step == "wait" and number == "0"):
            continue
        if record["at"][:16] in busy:
            dropped += 1; continue
        arms.setdefault(arm, {})[int(number)] = record["turns"][-1]["requests"][0]
    lines = ["| Picture | Rounds | Sent → created, median | Created → first word, median | Sent → first word, median (middle half) | Against the first row, paired | KB sent | Cached |",
             "|" + "---|" * 8]
    first = None
    for arm, rounds in sorted(arms.items(), key=lambda p: (p[0] != "none", int(p[0].split("-")[0]) if p[0] != "none" else 0)):
        ok = {n: r for n, r in rounds.items() if r.get("createdMS") and r.get("firstWordMS")}
        whole = {n: r["firstWordMS"] - (r.get("sentMS") or 0) for n, r in ok.items()}
        first = first or whole
        spread = sorted(whole.values())
        gaps = [whole[n] - first[n] for n in whole if n in first]
        cached = [100 * r["usage"]["cachedInputTokens"] / r["usage"]["inputTokens"] for r in ok.values()]
        lines.append(f"| {arm} | {len(ok)} | {median([r['createdMS'] - (r.get('sentMS') or 0) for r in ok.values()]):.0f} ms | "
                     f"{median([r['firstWordMS'] - r['createdMS'] for r in ok.values()]):.0f} ms | {median(whole.values()):.0f} ms "
                     f"({spread[len(spread) // 4]}–{spread[3 * len(spread) // 4]}) | {'—' if whole is first else f'{median(gaps):+.0f} ms'} | "
                     f"{median([r['bodyBytes'] / 1000 for r in ok.values()]):.0f} | {median(cached):.0f}% |")
    return "\n".join(lines) + (f"\n\n{dropped} answers left out because somebody was building." if dropped else "")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("results", type=Path)
    results = parser.parse_args().results.resolve()
    rows, out = score.load(results), []
    for step in ("choose", "confirm", "format", "low", "large", "earlier"):
        mine = [r for r in rows if r["step"] == step]
        if not mine:
            continue
        if step == "large":  # the winner's scale is another width on each display; one row for both
            for r in mine:
                r["arm"] = "scaled-jpeg80" if int(r["arm"].split("-")[0]) > 1280 else r["arm"]
        out += [f"## {step.capitalize()}", accuracy(mine) if step != "earlier" else earlier(mine)]
        if step in ("choose", "confirm"):
            out += [by_source(mine)]
        if step == "choose":
            out += [f"Candidate by the rule: {score.candidate(mine, plan.SIZES)} px"]
        if step in ("confirm", "low"):
            out += [rule(mine, arm) for arm, _ in by_arm(mine) if arm != "1280-jpeg80"]
    steps = {json.loads(l)["id"].split("/")[0] for l in (questions.raw(results) / "answers.jsonl").read_text().splitlines()}
    out += [part for step in ("time", "wait") if step in steps for part in (f"## {step.capitalize()}", timings(results, step))]
    (results / "tables.md").write_text("\n\n".join(out) + "\n")
    (results / "sheet.html").write_text(sheet([r for r in rows if r["source"] != "real"], "Every answer on the created screens"))
    (questions.raw(results) / "sheet.html").write_text(sheet(rows, "Every answer, real screens included (stays on this Mac)"))
    print("\n\n".join(out))


def earlier(rows):
    lines = ["| Old picture | Right | Opened it again | Requests per answer | First word, median |", "|---|---|---|---|---|"]
    for arm, mine in by_arm(rows):
        asked = [r["last"] for r in mine]
        lines.append(f"| {arm} | {sum(r['right'] for r in mine)} of {len(mine)} | {sum(any('view_image' in t for t in a['tools']) for a in asked)} | "
                     f"{sum(len(a['requests']) for a in asked) / len(asked):.1f} | {median([sum(q['doneMS'] for q in a['requests'][:-1]) + (a['requests'][-1].get('firstWordMS') or 0) for a in asked]):.0f} ms |")
    return "\n".join(lines)


if __name__ == "__main__":
    main()
