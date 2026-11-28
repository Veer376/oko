#!/usr/bin/env python3
"""Should Oko keep an earlier turn's screenshot in later requests, or replace it with a marker?

Replays Oko's own diagnostics (`harnessModelCall` events) under a "keep it when the turn after it
was long" rule and prints what that would have cost and saved against today's rule (always replace).
Reads token counts, byte counts and timings only; never request or answer text.

    keep    -> the screenshot's bytes ride on every later request of the chat (upload time)
    replace -> everything after the screenshot in the previous turn is read fresh once (cache miss)

Usage: scripts/replay-screenshot-retention.py [diagnostics folder]
"""

import collections
import glob
import json
import os
import statistics
import sys

IMAGE_TOKENS = 1300  # a 1280-pixel JPEG, measured 20 Nov 2026 (docs/oko-harness/REQUEST_PLAN.md)


def load(folder):
    calls = []
    for path in glob.glob(os.path.join(folder, "events-*.jsonl")):
        with open(path) as lines:
            for line in lines:
                try:
                    event = json.loads(line)
                except ValueError:
                    continue
                if event.get("event") != "harnessModelCall":
                    continue
                call = event["details"]["modelCall"]
                tokens = call.get("tokens") or {}
                if not tokens.get("input"):
                    continue
                call["conversation"] = event["context"].get("conversationID")
                call["turn"] = event["context"].get("interactionID")
                call["at"] = event["timestamp"]
                call["fresh"] = tokens["input"] - tokens.get("cachedInput", 0)
                calls.append(call)
    return sorted(calls, key=lambda call: (call["at"], call["index"]))


def fit(rows):
    """Least squares for y = a + b*x1 + c*x2, without numpy. rows: [(x1, x2, y)]."""
    n = len(rows)
    sums = [[n, sum(r[0] for r in rows), sum(r[1] for r in rows)],
            [sum(r[0] for r in rows), sum(r[0] * r[0] for r in rows), sum(r[0] * r[1] for r in rows)],
            [sum(r[1] for r in rows), sum(r[0] * r[1] for r in rows), sum(r[1] * r[1] for r in rows)]]
    right = [sum(r[2] for r in rows), sum(r[0] * r[2] for r in rows), sum(r[1] * r[2] for r in rows)]
    for i in range(3):  # Gauss-Jordan on the 3x3 normal equations
        pivot = sums[i][i]
        sums[i] = [value / pivot for value in sums[i]]
        right[i] /= pivot
        for j in range(3):
            if j != i:
                factor = sums[j][i]
                sums[j] = [a - factor * b for a, b in zip(sums[j], sums[i])]
                right[j] -= factor * right[i]
    return right


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/.oko/diagnostics")
    calls = load(folder)
    if not calls:
        raise SystemExit(f"No harnessModelCall events with token counts in {folder}")
    print(f"{len(calls)} requests, {calls[0]['at'][:10]} to {calls[-1]['at'][:10]}")

    # 1. What a megabyte and a cache miss cost before the model starts, on this Mac's network.
    timed = [c for c in calls if c.get("createdMS") and c["connection"].get("reused")]
    cutoff = sorted(c["createdMS"] for c in timed)[int(len(timed) * 0.95)]
    start, per_mb, per_k = fit([(c["requestBytes"] / 1e6, c["fresh"] / 1e3, c["createdMS"])
                                for c in timed if c["createdMS"] < cutoff])
    print(f"Wait before the model starts = {start:.0f} ms + {per_mb:.0f} ms per MB sent "
          f"+ {per_k:.0f} ms per 1,000 fresh tokens")
    worded = [c for c in timed if c.get("firstTextMS") and not c.get("webSearches")
              and not c["tokens"].get("reasoningOutput")]
    if len(worded) > 20:
        _, _, after_k = fit([(0.0001 * i, c["fresh"] / 1e3, c["firstTextMS"] - c["createdMS"])
                             for i, c in enumerate(worded)])
        print(f"After it starts, 1,000 fresh tokens add about {after_k:.0f} ms to the first word "
              f"(rough: {len(worded)} requests without reasoning)")
        per_k += max(0, after_k)

    # 2. Group requests into turns and chats.
    turns = collections.OrderedDict()
    for call in calls:
        turns.setdefault((call["conversation"], call["turn"]), []).append(call)
    chats = collections.OrderedDict()
    for (conversation, _), requests in turns.items():
        first, last = requests[0], requests[-1]
        tail = max(0, last["tokens"]["input"] + last["tokens"].get("output", 0) - first["tokens"]["input"])
        image = first["imageBytes"] / first["images"] if first.get("images") else 0
        chats.setdefault(conversation, []).append({"requests": len(requests), "tail": tail, "image": image})
    all_turns = [turn for chat in chats.values() for turn in chat]
    plain = [t["tail"] for t in all_turns if t["requests"] == 1]
    tooled = [t["tail"] for t in all_turns if t["requests"] > 1]
    images = [t["image"] for t in all_turns if t["image"]]
    print(f"{len(all_turns)} turns in {len(chats)} chats. A screenshot is {statistics.median(images) / 1e3:.0f} KB as sent.")
    print(f"After the screenshot, a turn adds: {statistics.median(plain):.0f} tokens with no tool call "
          f"({len(plain)} turns), {statistics.median(tooled):.0f} with tool calls ({len(tooled)} turns)")

    # 3. Replay: keep a screenshot when its turn added more than `threshold` tokens after it.
    fresh_today = sum(c["fresh"] for c in calls)
    print("\nKeep when the turn added more than | kept | fresh tokens avoided | later requests slowed | by, each | saved once, each")
    for threshold in (IMAGE_TOKENS, 3000, 5000, 10000):
        kept = avoided = slowed = 0
        extra_bytes = 0.0
        for chat in chats.values():
            carried = 0.0
            for position, turn in enumerate(chat):
                if carried:
                    extra_bytes += carried * turn["requests"]
                    slowed += turn["requests"]
                if position + 1 < len(chat) and turn["image"] and turn["tail"] > threshold:
                    kept += 1
                    avoided += turn["tail"]
                    carried += turn["image"]
        slower = extra_bytes / 1e6 * per_mb / slowed if slowed else 0
        faster = avoided / 1e3 * per_k / kept if kept else 0
        print(f"{threshold:>34,} | {kept:>4} | {avoided:>9,} ({100 * avoided / fresh_today:.0f}% of fresh) "
              f"| {slowed:>21} | +{slower:.0f} ms | -{faster:.0f} ms")


if __name__ == "__main__":
    main()
