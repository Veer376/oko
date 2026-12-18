"""Latency and accuracy of a live transcriber run (real-time feed).

For each clip:
  first-words lag  = first text seen − when speech starts
  last-word lag    = first moment the running transcript holds the clip's last word − when speech ends
  settled lag      = last change to the transcript − when speech ends
  word errors      = word-level edit distance between the final transcript and the script

Running transcript: Apple = finals so far + newest volatile after them;
Parakeet = its latest partial (it re-sends the whole text each time).

Usage: python3 analyze_stt.py results.json <apple|parakeet> "title"
"""

import json
import re
import statistics
import sys

rows = json.load(open(sys.argv[1]))
engine, title = sys.argv[2], sys.argv[3]
NUM = {"10": "ten", "2": "two"}


def words(s):
    ws = re.sub(r"[^\w\s']", " ", s.lower()).split()
    return [NUM.get(w, w) for w in ws]


def edits(a, b):
    d = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(b) + 1):
            cur = d[j]
            d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (a[i - 1] != b[j - 1]))
            prev = cur
    return d[len(b)]


def running(events):
    out, finals = [], ""
    for e in events:
        if engine == "apple":
            if e["kind"] == "final":
                finals += e["text"]
                out.append((e["t"], finals))
            else:
                out.append((e["t"], finals + e["text"]))
        elif e["kind"] == "partial":
            out.append((e["t"], e["text"]))
    return out


table = ["| Clip | First words | Last word shown | Settled | Word errors |", "|---|---:|---:|---:|---:|"]
firsts, lasts, settles, errs, total = [], [], [], 0, 0
for r in rows:
    c = r["clip"]
    run = running(r["events"])
    ref = words(c["text"])
    final = words(r["transcript"])
    last = ref[-1]
    first_t = next((t for t, s in run if s.strip()), None)
    last_t = next((t for t, s in run if t >= c["speech_end"] - 0.3 and words(s)[-1:] == [last]), None)
    settle_t = max((t for t, _ in run), default=None)
    e = edits(ref, final)
    errs += e
    total += len(ref)
    f = first_t - c["speech_start"] if first_t is not None else None
    l = last_t - c["speech_end"] if last_t is not None else None
    s = settle_t - c["speech_end"] if settle_t is not None else None
    firsts += [f] if f is not None else []
    lasts += [l] if l is not None else []
    settles += [s] if s is not None else []
    fmt = lambda x: f"{x:.2f} s" if x is not None else "never"
    table.append(f"| {c['file'].split('/')[-1]} | {fmt(f)} | {fmt(l)} | {fmt(s)} | {e}/{len(ref)} |")

summary = [f"### {title}", "",
           f"- Median time to first words: **{statistics.median(firsts):.2f} s** after speech starts",
           f"- Median time until the last word shows: **{statistics.median(lasts):.2f} s** after speech ends "
           f"(max {max(lasts):.2f} s; {len(rows) - len(lasts)} clip(s) never showed it)",
           f"- Median time until the text stops changing: **{statistics.median(settles):.2f} s** after speech ends",
           f"- Word error rate against the script: **{100 * errs / total:.1f}%** ({errs}/{total} words)",
           f"- Setup per session (not on the voice path if kept open): median "
           f"{statistics.median(r['setupSeconds'] for r in rows):.2f} s", ""]
print("\n".join(summary + table))
