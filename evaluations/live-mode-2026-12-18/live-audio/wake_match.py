"""Score wake-word detection by matching "hey oko" in a transcript.

strict: the words "hey oko" (or "heyoko") appear.
fuzzy:  "hey" (or "hi"/"hay") followed by a word that sounds close to "oko"
        (edit distance <= 1, or a listed sound-alike seen in the positive runs).
Usage: python3 wake_match.py results.json "title" """
import json, re, sys

ALIKE = {"oko", "ocho", "yoko", "arco", "oco", "orco", "okko", "echo", "oh", "coco", "okay"}


def dist(a, b):
    d = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(b) + 1):
            cur = d[j]; d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (a[i - 1] != b[j - 1])); prev = cur
    return d[len(b)]


def words(s):
    return re.sub(r"[^\w\s]", " ", s.lower()).split()


def strict(ws):
    return "heyoko" in ws or any(a == "hey" and b == "oko" for a, b in zip(ws, ws[1:]))


def fuzzy(ws, alike):
    return "heyoko" in ws or any(a in ("hey", "hi", "hay") and (dist(b, "oko") <= 1 or b in alike)
                                 for a, b in zip(ws, ws[1:]))


rows = json.load(open(sys.argv[1]))
print(f"### {sys.argv[2]}\n\n| Rule | Caught (of 32 'Hey Oko') | False wakes (of 64 near-misses) |\n|---|---:|---:|")
for name, rule in (("strict \"hey oko\"", strict),
                   ("fuzzy, close sounds only", lambda w: fuzzy(w, set())),
                   ("fuzzy + sound-alikes incl. okay/coco/echo", lambda w: fuzzy(w, ALIKE))):
    tp = sum(rule(words(r["transcript"])) for r in rows if r["clip"]["wake"] == "positive")
    fp = [r for r in rows if r["clip"]["wake"] == "negative" and rule(words(r["transcript"]))]
    print(f"| {name} | {tp}/32 | {len(fp)}/64 |")
    for r in fp[:4]:
        print(f"|  ↳ false wake | | \"{r['transcript'].strip()}\" |")
