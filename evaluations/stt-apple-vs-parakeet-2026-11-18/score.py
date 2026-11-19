"""Score stt-probe sessions against each clip directory's references.tsv.

usage: python3 score.py COHORT CLIPS_DIR
Reads results/COHORT-warm.jsonl (and -cold.jsonl if present); writes
results/COHORT-summary.json and results/COHORT-tables.md.
"""

from collections import defaultdict
import json
from pathlib import Path
import re
from statistics import median, quantiles
import sys

HERE = Path(__file__).resolve().parent
FILLERS = {"um", "uh", "uhm", "erm", "hmm", "mm", "ah"}
ONES = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen "
        "sixteen seventeen eighteen nineteen").split()
TENS = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()


def number_words(n):
    if n < 20:
        return ONES[n]
    if n < 100:
        return TENS[n // 10] + ("" if n % 10 == 0 else " " + ONES[n % 10])
    rest = n % 100
    return ONES[n // 100] + " hundred" + ("" if rest == 0 else " " + number_words(rest))


def clock_words(match):
    hour, minute = int(match[1]), int(match[2])
    return number_words(hour) + ("" if minute == 0 else " " + number_words(minute))


def words(text):
    """Lowercase spoken-form tokens: punctuation, case and digit formatting are not errors."""
    text = text.lower().replace("’", "'").replace("‘", "'").replace("%", " percent")
    text = re.sub(r"\b(\d{1,2})[:.](\d{2})\b", clock_words, text)
    text = re.sub(r"(?<=\d),(?=\d{3}\b)", "", text)
    tokens = []
    for token in re.findall(r"[a-z0-9]+(?:'[a-z0-9]+)*", text):
        if token.isdigit() and int(token) < 1000:
            tokens.extend(number_words(int(token)).split())
        elif token not in FILLERS:
            tokens.append(token)
    return tokens


def edit_distance(ref, hyp):
    row = list(range(len(hyp) + 1))
    for i, a in enumerate(ref, 1):
        previous, row[0] = row[0], i
        for j, b in enumerate(hyp, 1):
            previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (a != b))
    return row[-1]


def term_hit(term, hyp):
    """A term counts when adjacent hypothesis tokens spell it, ignoring spaces: `X code` finds Xcode."""
    target = "".join(words(term))
    return any("".join(hyp[i:j]) == target for i in range(len(hyp)) for j in range(i + 1, min(len(hyp), i + 4) + 1))


def stats(values):
    values = sorted(v for v in values if v is not None)
    if not values:
        return None
    p90 = quantiles(values, n=10, method="inclusive")[8] if len(values) > 1 else values[0]
    return {"n": len(values), "p50": round(median(values), 1), "p90": round(p90, 1), "max": round(values[-1], 1)}


def load_jsonl(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line.strip()] if path.exists() else []


def read_references(clips):
    rows = (clips / "references.tsv").read_text().splitlines()[1:]
    references = {}
    for row in rows:
        fields = row.split("\t")
        if len(fields) >= 2 and fields[0]:
            terms = [t.strip() for t in fields[2].split(",") if t.strip()] if len(fields) > 2 else []
            references[fields[0]] = {"text": fields[1], "terms": terms}
    return references


def score_session(session, reference):
    ref, hyp = words(reference["text"]), words(session["text"])
    return {"words": len(ref), "errors": edit_distance(ref, hyp),
            "terms": len(reference["terms"]), "hits": sum(term_hit(t, hyp) for t in reference["terms"])}


def summarize(warm, cold, references):
    arms = defaultdict(list)
    for session in warm:
        if session["clip"] in references:
            arms[session["arm"]].append({**session, **score_session(session, references[session["clip"]])})
    summary = {}
    for arm, sessions in arms.items():
        ok = [s for s in sessions if not s.get("error")]
        by_clip = defaultdict(set)
        for s in ok:
            by_clip[s["clip"]].add(" ".join(words(s["text"])))
        word_total = sum(s["words"] for s in ok)
        summary[arm] = {
            "sessions": len(sessions), "failed_sessions": len(sessions) - len(ok), "clips": len(by_clip),
            "wer": round(100 * sum(s["errors"] for s in ok) / word_total, 2) if word_total else None,
            "exact_sessions": sum(s["errors"] == 0 for s in ok),
            "term_hits": sum(s["hits"] for s in ok), "terms": sum(s["terms"] for s in ok),
            "clips_with_varying_text": sum(len(texts) > 1 for texts in by_clip.values()),
            "release_to_final_ms": stats(s["releaseToFinalMs"] for s in ok),
            "first_partial_ms": stats(s.get("firstPartialMs") for s in ok),
            "sessions_with_partial": sum(s.get("firstPartialMs") is not None for s in ok),
            "first_text_ms": stats(s["firstTextMs"] for s in ok),
            "setup_ms": stats(s["setupMs"] for s in ok),
            "cpu_ms": stats(s["cpuMs"] for s in ok),
            "cpu_ms_per_audio_second": stats(s["cpuMs"] / s["audioSeconds"] for s in ok),
            "inference_footprint_mb": stats(s.get("inferenceFootprintMB") for s in ok),
            "inference_peak_mb": stats(s.get("inferencePeakMB") for s in ok),
            "inference_resident_mb": stats(s.get("inferenceResidentMB") for s in ok),
        }
    cold_summary = {}
    for arm in sorted({s["arm"] for s in cold}):
        trials = [s for s in cold if s["arm"] == arm and not s.get("error")]
        cold_summary[arm] = {
            "trials": len(trials), "failed": sum(1 for s in cold if s["arm"] == arm and s.get("error")),
            "distinct_inference_processes": len({tuple(s["inferencePIDs"]) for s in trials}),
            "prepare_ms": stats(s.get("prepareMs") for s in trials), "setup_ms": stats(s["setupMs"] for s in trials),
            "first_text_ms": stats(s["firstTextMs"] for s in trials),
            "release_to_final_ms": stats(s["releaseToFinalMs"] for s in trials),
            "cpu_ms": stats(s["cpuMs"] for s in trials),
            "inference_peak_mb": stats(s.get("inferencePeakMB") for s in trials),
        }
    return arms, summary, cold_summary


def per_clip_medians(arms):
    per_clip = defaultdict(dict)
    for arm, sessions in arms.items():
        for clip in {s["clip"] for s in sessions}:
            mine = [s for s in sessions if s["clip"] == clip and not s.get("error")]
            if mine:
                per_clip[clip][arm] = {
                    "errors": sorted(s["errors"] for s in mine), "words": mine[0]["words"],
                    "ms": median(s["releaseToFinalMs"] for s in mine), "text": mine[0]["text"],
                    "seconds": mine[0]["audioSeconds"]}
    return per_clip


def fmt(value, key="p50"):
    return "—" if not value else f"{value[key]:.0f}"


def tables(arms, summary, cold_summary, references):
    order = sorted(summary, key=lambda arm: (arm != "parakeet", arm))
    lines = ["| Arm | WER | Exact | Key terms | Release→final p50 / p90 ms | First partial p50 ms (sessions) "
             "| Setup p50 ms | CPU ms / audio s | Footprint MB (peak) | Resident MB |",
             "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for arm in order:
        s = summary[arm]
        ok = s["sessions"] - s["failed_sessions"]
        lines.append(
            f"| {arm} | {s['wer']:.1f}% | {s['exact_sessions']}/{ok} | {s['term_hits']}/{s['terms']} "
            f"| {fmt(s['release_to_final_ms'])} / {fmt(s['release_to_final_ms'], 'p90')} "
            f"| {fmt(s['first_partial_ms'])} ({s['sessions_with_partial']}/{ok}) | {fmt(s['setup_ms'])} "
            f"| {fmt(s['cpu_ms_per_audio_second'])} | {fmt(s['inference_footprint_mb'])} ({fmt(s['inference_peak_mb'], 'max')}) "
            f"| {fmt(s['inference_resident_mb'])} |")
    if cold_summary:
        lines += ["", "| Arm (fresh process) | Trials | Prepare p50 (max) ms | Press→ready p50 (max) ms "
                  "| Release→final p50 (max) ms | First text p50 ms |", "|---|---:|---:|---:|---:|---:|"]
        for arm in sorted(cold_summary, key=lambda arm: (arm != "parakeet", arm)):
            c = cold_summary[arm]
            lines.append(f"| {arm} | {c['trials']} | {fmt(c['prepare_ms'])} ({fmt(c['prepare_ms'], 'max')}) "
                         f"| {fmt(c['setup_ms'])} ({fmt(c['setup_ms'], 'max')}) "
                         f"| {fmt(c['release_to_final_ms'])} ({fmt(c['release_to_final_ms'], 'max')}) "
                         f"| {fmt(c['first_text_ms'])} |")
    per_clip = per_clip_medians(arms)
    if "parakeet" in summary:
        lines += ["", "Paired with Parakeet on the same clips (median over rounds):", "",
                  "| Arm | Clips with fewer errors | Same | More errors | Median per-clip release→final Δ ms |",
                  "|---|---:|---:|---:|---:|"]
        for arm in order[1:]:
            pairs = [(row[arm], row["parakeet"]) for row in per_clip.values() if arm in row and "parakeet" in row]
            better = sum(median(a["errors"]) < median(p["errors"]) for a, p in pairs)
            worse = sum(median(a["errors"]) > median(p["errors"]) for a, p in pairs)
            delta = median(a["ms"] - p["ms"] for a, p in pairs) if pairs else 0
            lines.append(f"| {arm} | {better} | {len(pairs) - better - worse} | {worse} | {delta:+.0f} |")
    lines += ["", "Per clip: word errors (median over rounds) · median release→final ms.", "",
              "| Clip | Words | Audio s | " + " | ".join(order) + " |", "|---|---:|---:|" + "---:|" * len(order)]
    for clip in sorted(per_clip):
        row = per_clip[clip]
        any_arm = next(iter(row.values()))
        cells = [f"{median(row[a]['errors']):.0f} · {row[a]['ms']:.0f}" if a in row else "—" for a in order]
        lines.append(f"| {clip} | {any_arm['words']} | {any_arm['seconds']:.1f} | " + " | ".join(cells) + " |")
    lines += ["", "Transcripts where any arm made an error (round 1):", ""]
    for clip in sorted(per_clip):
        row = per_clip[clip]
        if all(median(v["errors"]) == 0 for v in row.values()):
            continue
        lines.append(f"- **{clip}** reference: {references[clip]['text']}")
        for arm in order:
            if arm in row and median(row[arm]["errors"]) > 0:
                lines.append(f"  - {arm}: {row[arm]['text']}")
    return "\n".join(lines) + "\n"


def main(cohort, clips):
    results = HERE / "results"
    references = read_references(Path(clips))
    warm = load_jsonl(results / f"{cohort}-warm.jsonl")
    cold = load_jsonl(results / f"{cohort}-cold.jsonl")
    arms, summary, cold_summary = summarize(warm, cold, references)
    (results / f"{cohort}-summary.json").write_text(
        json.dumps({"warm": summary, "cold": cold_summary}, indent=2, sort_keys=True) + "\n")
    markdown = tables(arms, summary, cold_summary, references)
    (results / f"{cohort}-tables.md").write_text(markdown)
    print(markdown)


if __name__ == "__main__":
    main(*sys.argv[1:3])
