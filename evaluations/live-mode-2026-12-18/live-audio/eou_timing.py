"""When did the Parakeet end-of-utterance signal fire, relative to the real end of speech?
A clip with a mid-sentence pause should NOT fire before speech_end.
Usage: python3 eou_timing.py results.json"""
import json, sys
rows = json.load(open(sys.argv[1]))
early = late = 0
lags = []
print("| Clip | Mid pause | Speech ends | EOU fired | vs end |", "|---|---:|---:|---:|---:|", sep="\n")
for r in rows:
    c = r["clip"]; eou = [e for e in r["events"] if e["kind"] == "eou"]
    t = eou[0]["t"] if eou else None
    lag = None if t is None else t - c["speech_end"]
    if lag is not None and lag < -0.2: early += 1
    elif lag is not None: lags.append(lag)
    else: late += 1
    print(f"| {c['file'].split('/')[-1]} | {c.get('mid_pause') or '-'} | {c['speech_end']:.2f} s | "
          f"{'%.2f s' % t if t else 'never'} | {'%+.2f s' % lag if lag is not None else ''} |")
lags.sort()
print(f"\nFired before the person finished: {early}/{len(rows)}; never fired: {late}; "
      f"median after the real end: {lags[len(lags)//2]:.2f} s" if lags else "")
