"""Right or wrong, and how sure. Reads answers.jsonl, writes nothing.

    answer + the statements Oko would speak ──► reading   an accepted value stands in it
    first pointer, 0…1000 of the picture    ──► pointing  inside the target, and nearer to it than to its neighbours
    right or wrong per question ──► share right per picture ──► difference with 1280, paired
                                └─► the 95% interval of that difference: draw the screens again 10,000 times

`verdicts.json` holds what a person decided after reading: one verdict for an answer, whatever picture it came from.
"""

import json
import random
import re

import questions

SLACK = 4        # points a pointer may land outside its target: the width of the pointer's own tip
DRAWN_SLACK = 8  # the rule of 28 November for its 24 questions: 16 pixels
# What counts as "as good as today", fixed before the first run.
MOST_WORSE, LOWEST, KIND_WORSE = 2, -5, 10

ONES = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
TENS = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()


def plain(text):
    """Lower case, one kind of quote and dash, no spaces, commas or marks, so "€ 1,240.50" is "€1240.50".
    A comma with a space between two numbers keeps them apart: "December 18, 2026" is not 182026."""
    text = text.lower().translate(str.maketrans("“”‘’–—−", "\"\"''---"))
    text = re.sub(r"(?<=\d), +(?=\d)", "|", re.sub(r"(?<=\d) ?per ?cent\b", "%", text))
    return re.sub(r"[\s,`*_\"\\]", "", text)


def in_words(number):
    if number < 20:
        return ONES[number]
    return TENS[number // 10] + ("" if number % 10 == 0 else "-" + ONES[number % 10])


def ways(value):
    """13:57 is also 1:57 pm; 27 is also twenty-seven."""
    found = [value]
    clock = re.fullmatch(r"(\d{1,2}):(\d\d)", value)
    if clock:
        hour, minute = int(clock[1]), clock[2]
        half = "pm" if hour >= 12 else "am"
        found += [f"{(hour - 1) % 12 + 1}:{minute}{half}", f"{(hour - 1) % 12 + 1}:{minute}{half[0]}.m."]
    return found


def holds(text, accepted):
    said = plain(text)
    for value in accepted:
        for way in ways(value):
            wanted = plain(way)
            before = r"(?<![\d.:])" if wanted[:1].isdigit() else ""
            after = r"(?!\d|[.:]\d)" if wanted[-1:].isdigit() else ""
            if re.search(before + re.escape(wanted) + after, said):
                return True
        if value.isdigit() and int(value) < 100 and re.search(rf"\b{in_words(int(value)).replace('-', '[- ]')}\b(?![- ]({'|'.join(ONES[1:10])})\b)", text.lower()):
            return True
    return False


def distance(point, box):
    x, y, w, h = box
    return (max(x - point[0], 0, point[0] - x - w) ** 2 + max(y - point[1], 0, point[1] - y - h) ** 2) ** 0.5


def judge(screen, question, record):
    """(right, how far from the middle of the target in points)"""
    if question["kind"] == "read":
        return holds(record["answer"] + " " + " ".join(record["statements"]), question["accept"]), None
    if not record.get("pointed"):
        return False, None
    point = [record["pointed"][0] / 1000 * screen["points"][0], record["pointed"][1] / 1000 * screen["points"][1]]
    x, y, w, h = question["box"]
    middle = ((point[0] - x - w / 2) ** 2 + (point[1] - y - h / 2) ** 2) ** 0.5
    off = distance(point, question["box"])
    near = off <= (DRAWN_SLACK if screen["kind"] == "drawn" else SLACK)
    return near and all(off <= distance(point, other) for other in question.get("beside", [])), middle


def said(record):
    return " ".join([record["answer"], *record["statements"]]).strip()


def load(folder, step=None):
    """One row per answered job. A job that failed and was asked again counts once, with the answer it got."""
    here, rows = questions.screens(), {}
    hand = folder / "verdicts.json"
    verdicts = {}
    for file in (hand, questions.raw(folder) / "verdicts-real.json"):
        if file.exists():
            verdicts |= {(v["screen"], v["question"], plain(v["answer"])): v["right"] for v in json.loads(file.read_text())}
    for line in (questions.raw(folder) / "answers.jsonl").read_text().splitlines():
        record = json.loads(line)
        name, screen, question, picture, number = record["id"].split("/")
        if record.get("error") or (step and name != step) or name in ("time", "wait", "chats", "warm"):
            continue
        asked = next(q for q in here[screen]["questions"] if q["id"] == question)
        last = record["turns"][-1]
        right, off = judge(here[screen], asked, last)
        right = verdicts.get((screen, question, plain(said(last))), right)
        rows[record["id"]] = dict(step=name, screen=screen, question=question, arm=picture, round=int(number), right=right, off=off,
                                  kind=asked["kind"], size=asked.get("size", "text"), source=here[screen]["kind"],
                                  display=here[screen]["display"], record=record, asked=asked, last=last, said=said(last))
    return list(rows.values())


def share(rows):
    return 100 * sum(r["right"] for r in rows) / len(rows) if rows else float("nan")


def compare(rows, arm, base="1280-jpeg80", draws=10_000):
    """How many points better (+) or worse (-) than `base`, over the questions both were asked, with its 95% interval."""
    both = {}
    for r in rows:
        if r["arm"] in (arm, base):
            both.setdefault((r["screen"], r["question"], r["round"]), {})[r["arm"]] = r["right"]
    screens = {}
    for (screen, _, _), pair in both.items():
        if len(pair) == 2 or arm == base:
            total = screens.setdefault(screen, [0, 0])
            total[0] += pair[arm] - pair[base]; total[1] += 1
    parts = list(screens.values())
    if not parts:
        return None
    dice, seen = random.Random(questions.SEED), []
    for _ in range(draws):
        drawn = dice.choices(parts, k=len(parts))
        seen.append(100 * sum(d for d, _ in drawn) / sum(n for _, n in drawn))
    seen.sort()
    return {"difference": 100 * sum(d for d, _ in parts) / sum(n for _, n in parts), "low": seen[int(draws * 0.025)],
            "high": seen[int(draws * 0.975)], "asked": sum(n for _, n in parts), "screens": len(parts)}


def verdict(rows, arm, base="1280-jpeg80"):
    """The rule, part by part. Every part has to hold; nothing is rounded in the candidate's favour."""
    tests = []
    for kind in ("read", "point"):
        mine = [r for r in rows if r["kind"] == kind]
        whole = compare(mine, arm, base)
        tests.append((f"{kind}: at most {MOST_WORSE} points worse", whole["difference"] >= -MOST_WORSE, whole["difference"]))
        tests.append((f"{kind}: interval not below {LOWEST}", whole["low"] >= LOWEST, whole["low"]))
        for number in sorted({r["round"] for r in mine}):
            one = compare([r for r in mine if r["round"] == number], arm, base)
            tests.append((f"{kind}: round {number} alone at most {MOST_WORSE} points worse", one["difference"] >= -MOST_WORSE, one["difference"]))
    for size in ("normal", "small", "dense"):
        mine = [r for r in rows if r["size"] == size]
        if mine:
            one = compare(mine, arm, base)
            tests.append((f"{size} targets: at most {KIND_WORSE} points worse", one["difference"] >= -KIND_WORSE, one["difference"]))
    return tests


def candidate(rows, sizes):
    """The smallest size that is, like every size above it, close enough to 1280 on the choosing questions."""
    best = sizes[0]
    for size in sizes[1:]:
        arm = f"{size}-jpeg80"
        close = all(compare([r for r in rows if r["kind"] == k], arm)["difference"] >= -MOST_WORSE for k in ("read", "point"))
        kinds = all(compare([r for r in rows if r["size"] == s], arm)["difference"] >= -KIND_WORSE for s in ("normal", "small", "dense"))
        if not (close and kinds):
            break
        best = size
    return best


def hardest(rows, count=60):
    """The choosing questions with the most wrong answers over all sizes; between equals, the smallest target first."""
    wrong = {}
    for r in rows:
        key = (r["screen"], r["question"])
        box = r["asked"].get("box")
        wrong.setdefault(key, [0, min(box[2], box[3]) if box else 11])
        wrong[key][0] -= not r["right"]
    return sorted(wrong, key=lambda key: (*wrong[key], key))[:count]
