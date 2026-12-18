"""Stop-speaking → send, in ms, for LiveTurn runs.

  cut off       = sent while the person was still mid-sentence (before their real end)
  stop → send   = sentAt − real end of speech, for clips not cut off
  breakdown     = stop → last word on screen → pause trigger / judge asked → judge answered

Usage: python3 analyze_liveturn.py "title" run1.json [run2.json ...]  -> Markdown
"""

import json
import statistics
import sys


def ms(x):
    return f"{x * 1000:.0f}"


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(p * (len(xs) - 1))))]


print(f"### {sys.argv[1]}\n")
print("| Run | Cut off mid-sentence | Stop → send, median | p90 | Max | Sent by judge / fallback / pause | Under 1.5 s |")
print("|---|---:|---:|---:|---:|---|---:|")
details = []
for path in sys.argv[2:]:
    rows = json.load(open(path))
    name = path.split("/")[-1].removeprefix("liveturn-").removesuffix(".json")
    cut = [r for r in rows if r["sentAt"] is not None and r["sentAt"] < r["speechEnd"] - 0.05]
    ok = [r for r in rows if r not in cut and r["sentAt"] is not None]
    lags = [r["sentAt"] - r["speechEnd"] for r in ok]
    by = {k: sum(r["sentBy"] == k for r in ok) for k in ("judge", "fallback", "pause")}
    under = sum(l < 1.5 for l in lags)
    print(f"| {name} | {len(cut)}/{len(rows)} | {ms(statistics.median(lags))} ms | {ms(pct(lags, .9))} ms | "
          f"{ms(max(lags))} ms | {by['judge']} / {by['fallback']} / {by['pause']} | {under}/{len(ok)} |")
    word = [r["lastWordAt"] - r["speechEnd"] for r in ok if r["lastWordAt"] is not None]
    asked, judge = [], []
    for r in ok:
        final = [j for j in r["judgements"] if not j["stale"] and j["text"] == r["sentText"]]
        if final:
            asked.append(final[-1]["askedAt"] - r["lastWordAt"])
            judge.append(final[-1]["answeredAt"] - final[-1]["askedAt"])
    line = f"- **{name}**: stop → last word shown {ms(statistics.median(word))} ms"
    if asked:
        line += (f"; last word → judge asked {ms(statistics.median(asked))} ms; "
                 f"judge answered in {ms(statistics.median(judge))} ms (max {ms(max(judge))})")
    details.append(line)
    for r in cut:
        details.append(f"  - cut off: sent \"{r['sentText']}\" at {r['sentAt']:.2f} s (speech ends {r['speechEnd']:.2f} s)")
    for r in ok:
        if r["sentBy"] == "fallback":
            details.append(f"  - judge kept saying WAIT, fallback sent \"{r['sentText']}\"")
print("\nMedians, for clips that were not cut off:\n")
print("\n".join(details))
