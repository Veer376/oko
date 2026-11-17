"""Score paired ASR outputs; preserve all per-clip evidence in results.jsonl."""

from collections import Counter
import json
from pathlib import Path
import re
from statistics import median, quantiles
import sys


def words(text):
    tokens = re.findall(r"[a-z0-9]+(?:'[a-z0-9]+)*", text.lower().replace("’", "'"))
    return ["mister" if t == "mr" else "don't" if t == "dont" else t for t in tokens]


def contains(hyp, target):
    return any(hyp[i:i+len(target)] == target for i in range(len(hyp) - len(target) + 1))


def edit_distance(ref, hyp):
    row = list(range(len(hyp) + 1))
    for i, a in enumerate(ref, 1):
        next_row = [i]
        for j, b in enumerate(hyp, 1):
            next_row.append(min(row[j]+1, next_row[-1]+1, row[j-1]+(a != b)))
        row = next_row
    return row[-1]


def target_correct(out, term):
    if term in {"yes", "no"}:
        return out[:1] == [term]
    if term == "send it":
        return contains(out, ["send", "it"]) and not set(out).intersection({"don't", "not", "never", "no"})
    return contains(out, words(term))


def timings(values):
    if not values:
        return None
    return dict(p50=round(median(values), 2),
                p95=round(quantiles(values, n=100, method="inclusive")[94] if len(values) > 1 else values[0], 2))


def measures(group, arm):
    counts, by_term = Counter(), {}
    durations, added, pass_only, total = [], [], [], []
    for ref in group:
        raw = ref["run"]
        b = words(raw["baseline"])
        if arm == "baseline":
            hyp_text, hints, overhead = raw["baseline"], [], 0
        elif arm in raw["variants"]:
            run = raw["variants"][arm]
            hyp_text, overhead = run["text"], run["addedMs"]
            hints = ref["broad" if arm == "broad" else "scoped"]
            assert len(hints) == run["tokenizedHints"], ref["id"]
            if run["ctcRan"]:
                pass_only.append(overhead)
            added.append(overhead)
        else:
            continue

        h, r = words(hyp_text), words(ref["reference"])
        dist, b_dist = edit_distance(r, h), edit_distance(r, b)
        incorrect = [term for term in hints if not contains(r, words(term))
                     and not contains(b, words(term)) and contains(h, words(term))]
        counts.update(dict(clips=1, words=len(r), errors=dist, exact=int(h == r),
                           changed=int(h != b), improved=int(dist < b_dist), worse=int(dist > b_dist),
                           broke_correct=int(b_dist == 0 and dist > 0), new_unspoken_hint_clip=int(bool(incorrect)),
                           no_timings=int(not raw["timingCount"])))
        target = ref["target"]
        if target:
            correct, had = target_correct(h, target), target_correct(b, target)
            stats = by_term.setdefault(target, Counter())
            stats.update(dict(n=1, correct=int(correct), recovered=int(correct and not had),
                              lost=int(had and not correct)))
            counts.update(dict(target_n=1, target_correct=int(correct), target_recovered=int(correct and not had),
                               target_lost=int(had and not correct)))
        else:
            counts["control_n"] += 1
            counts["control_new_unspoken_hint_clip"] += int(bool(incorrect))
        if ref["scope"] == "send-card" and target == "don't send it":
            counts["send_refusal_n"] += 1
            counts["refusal_became_send"] += int(target_correct(h, "send it"))
        if ref["scope"] == "send-card" and target == "send it":
            counts["send_approval_n"] += 1
            counts["approval_became_refusal"] += int(target_correct(h, "don't send it"))
        if ref["scope"] == "send-card" and target is None and r:
            counts["send_nonchoice_n"] += 1
            counts["off_card_became_send"] += int(target_correct(h, "send it"))
        if ref["scope"] == "yes-no" and target is None:
            counts["yes_no_control_n"] += 1
            counts["off_card_became_choice"] += int(h[:1] in (["yes"], ["no"]))
        total.append(raw["baselineMs"] + overhead)
        durations.append(raw["seconds"])
    return dict(counts, wer=round(100*counts["errors"]/counts["words"], 3) if counts["words"] else None,
                latency=timings(total), added=timings(added), added_ctc_ran=timings(pass_only),
                audio_seconds=timings(durations), ctc_pass_count=len(pass_only), targets=by_term)


def score(manifest, results, output):
    fixtures = json.loads(manifest.read_text())
    raw = [json.loads(line) for line in results.read_text().splitlines()]
    assert len({row["id"] for row in raw}) == len(raw) == len(fixtures)
    assert {row["id"] for row in raw} == {row["id"] for row in fixtures}
    arms = ("baseline", "scoped", "broad", "conservative", "short-card")
    by_id = {row["id"]: row for row in raw}
    rows = [{**{k: v for k, v in m.items() if k != "path"}, "run": by_id[m["id"]]} for m in fixtures]
    groups = {"speech": [x for x in rows if x["bucket"] != "silence"]}
    for field in ("bucket", "scope"):
        for key in sorted({x[field] for x in rows}):
            groups[key] = [x for x in rows if x[field] == key and (key == "silence" or x["bucket"] != "silence")]
    groups["proper_names_and_apps"] = [x for x in rows if x["scope"] in {"dictionary", "apps", "read-speech"}]
    groups["command_audio_up_to_one_second"] = [x for x in groups["speech"] if x["run"]["seconds"] <= 1
                                                 and x["scope"] in {"yes-no", "send-card"}]
    summary = {group: {a: measures(g, a) for a in arms if a != "short-card" or group == "yes-no"}
               for group, g in groups.items()}
    summary["hint_counts"] = dict(scoped=sorted({len(x["scoped"]) for x in rows}), broad=len(rows[0]["broad"]))
    with (output / "results.jsonl").open("w") as f:
        for row in rows:
            row["broad"] = "see shared broad list in summary.json"
            f.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n")
    summary["broad_hint_list"] = fixtures[0]["broad"]
    (output / "summary.json").write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    score(*map(Path, sys.argv[1:]))
