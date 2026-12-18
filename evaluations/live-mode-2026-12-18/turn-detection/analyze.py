"""Summarise a judge run: accuracy and latency by size, kind and style, plus every miss.

Usage: python3 analyze.py results.json [title]  -> prints Markdown.
"""

import json
import statistics
import sys

rows = json.load(open(sys.argv[1]))
title = sys.argv[2] if len(sys.argv) > 2 else sys.argv[1]


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(p * (len(xs) - 1))))]


def line(name, rs):
    ok = sum(r["correct"] for r in rs)
    ms = [r["ms"] for r in rs]
    early = sum(1 for r in rs if r["label"] == "WAIT" and r["answer"] == "SEND")
    late = sum(1 for r in rs if r["label"] == "SEND" and r["answer"] != "SEND")
    return (f"| {name} | {ok}/{len(rs)} ({100*ok/len(rs):.0f}%) | {early} | {late} | "
            f"{statistics.median(ms):.0f} ms | {pct(ms, .9):.0f} ms |")


out = [f"### {title}", "",
       "| Group | Correct | Cut the person off (WAIT→SEND) | Made them wait (SEND→WAIT) | Median latency | p90 latency |",
       "|---|---:|---:|---:|---:|---:|", line("All", rows)]
for key, vals in (("size", ("small", "medium", "long")), ("kind", ("obvious", "tough")),
                  ("style", ("punctuated", "bare"))):
    for v in vals:
        rs = [r for r in rows if r[key] == v]
        if rs:
            out.append(line(f"{key}: {v}", rs))
out += ["", "Misses:", ""]
for r in rows:
    if not r["correct"]:
        out.append(f"- want {r['label']}, got {r['answer']} ({r['kind']}, {r['style']}): \"{r['text']}\"")
print("\n".join(out))
