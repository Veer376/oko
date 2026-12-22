#!/usr/bin/env python3
"""What it costs to keep old pictures in a chat, and what it costs to drop them.

    request n     [ prefix | turn 1: words, picture, answer | turn 2 … | turn n: words, picture ]
                    └────── same as the last request: read from the cache ──────┘ └─ new: written ─┘

    The last answer is always new: the cache holds what was sent, not what came back. In Oko's own records of
    18 to 22 December the cached part was the request before, less the 135 tokens of runtime facts at its end.

    keep          every old picture is read again on every call             cheap per call, never ends
    swap          a note takes its place, so the text after it is new again   paid once per picture

A provider's cache knows only one thing: how much of the front is the same as last time. So the script builds
both requests piece by piece, finds where they stop being equal, and prices the two sides. Nothing else is assumed.

    drop_maths.py                 the tables
    drop_maths.py check RESULTS   the same sums against the chats that were really sent
"""

import argparse
import json
import math
from pathlib import Path

import questions

# Official pages, read on 22 December 2026. Dollars per million tokens; Astra's plan in ChatGPT credits per million.
#   developers.openai.com/api/docs/pricing · platform.claude.com/docs/en/about-claude/pricing · help.openai.com/en/articles/12642688
PRICES = {
    "gpt-6.3-astra": dict(write=10.0, read=0.40, out=40.0, unit="$", picture="patches"),
    "gpt-6.3-astra, ChatGPT plan": dict(write=200.0, read=10.0, out=1000.0, unit="credits", picture="patches"),
    "Claude Sonnet 5.5": dict(write=2.50, read=0.10, out=10.0, unit="$", picture="tiles28"),
    "Claude Haiku 5.5": dict(write=0.125, read=0.01, out=0.50, unit="$", picture="tiles28"),
}
SIZES = {1280: (1280, 832), 1024: (1024, 666), 896: (896, 582), 768: (768, 499), 640: (640, 416)}
PREFIX = 15_800  # Oko's rules, tools and skills, recorded on 21 December
NOTE = 45        # "[Earlier screenshot removed. To see it again: view_image <path>]"


def patches(width, height):
    """OpenAI: 32-pixel patches, 1.2 tokens each."""
    return math.ceil(math.ceil(width / 32) * math.ceil(height / 32) * 1.2)


def picture_tokens(size, how="patches"):
    width, height = SIZES[size]
    if how == "patches":
        return patches(width, height)
    return math.ceil(width / 28) * math.ceil(height / 28)  # Anthropic: 28-pixel patches


def chat(turns, rule, picture, text, calls=1, note=NOTE, words=None, prefix=PREFIX):
    """The requests of one chat. Each is a list of pieces (name, tokens); equal names are equal bytes.

    rule   "keep" · "none" · ("last", k): the newest k pictures stay · ("clear", x): all old ones go once, every x turns
           "swap" is ("last", 1), what the app does today
    words  the part of `text` in front of the picture: the question and the window's name
    """
    words = 0.3 * text if words is None else words
    if rule == "swap":
        rule = ("last", 1)
    requests, dropped = [], set()
    for now in range(1, turns + 1):
        if isinstance(rule, tuple):
            kind, count = rule
            if kind == "last":
                dropped |= set(range(1, now - count + 1))
            elif (now - 1) % count == 0:
                dropped |= set(range(1, now))
        for call in range(1, calls + 1):
            pieces = [("prefix", prefix)]
            for turn in range(1, now + 1):
                pieces.append((f"words {turn}", words))
                if rule != "none":
                    pieces.append((f"note {turn}", note) if turn in dropped else (f"picture {turn}", picture))
                done = calls if turn < now else call - 1  # what the model has written in this turn so far
                pieces += [(f"answer {turn}.{part}", (text - words) / calls) for part in range(1, done + 1)]
            requests.append(pieces)
    return requests


def tokens(requests):
    """(new, cached) of each request: the cache holds the front that equals the request before."""
    found, last = [], []
    for pieces in requests:
        same = 0
        for mine, before in zip(pieces, last):
            if mine != before:
                break
            same += mine[1]
        if not last:
            same = pieces[0][1]  # the prefix is warm from other chats
        found.append((sum(p[1] for p in pieces) - same, same))
        last = pieces
    return found


def cost(requests, price, cold=0.0):
    """Input money for the chat. `cold` is the share of calls that find an empty cache and pay for everything anew."""
    return sum(((new * price["write"] + cached * price["read"]) * (1 - cold) + (new + cached) * price["write"] * cold) / 1e6
               for new, cached in tokens(requests))


def last_cheaper_turn(picture, text, price, cold=0.0, calls=1, most=200):
    """The longest chat for which keeping every picture costs no more than today's note next turn."""
    best = 1
    for turns in range(2, most + 1):
        if cost(chat(turns, "keep", picture, text, calls), price, cold) > cost(chat(turns, "swap", picture, text, calls), price, cold):
            return best
        best = turns
    return best


def reopening(picture, text, price, turn):
    """One `view_image`: one more call that reads the whole chat again, and the picture as new."""
    pieces = chat(turn, "swap", picture, text)[-1]
    return (sum(p[1] for p in pieces) * price["read"] + (picture + 60) * price["write"] + 40 * price["out"]) / 1e6


def money(value, unit):
    return f"${value:.3f}" if unit == "$" else f"{value:.1f} credits"


def tables():
    print("Picture tokens\n\n| Size | OpenAI | Claude |\n|---|---|---|")
    for size in SIZES:
        print(f"| {size} | {picture_tokens(size):,} | {picture_tokens(size, 'tiles28'):,} |")
    for name, price in PRICES.items():
        print(f"\n{name}: keeping every picture is cheaper up to turn …\n\n| Size | 50 tokens a turn | 200 | 2,200 in 3 calls | 200, 1 call in 6 cold | 2,200 in 3 calls, 1 in 6 cold |\n|---|---|---|---|---|---|")
        for size in SIZES:
            picture = picture_tokens(size, price["picture"])
            cells = [last_cheaper_turn(picture, t, price, cold, calls) for t, cold, calls in
                     ((50, 0, 1), (200, 0, 1), (2200, 0, 3), (200, 1 / 6, 1), (2200, 1 / 6, 3))]
            print(f"| {size} | " + " | ".join("200+" if c >= 200 else str(c) for c in cells) + " |")
    rules = {"keep all": "keep", "note next turn (today)": "swap", "keep the last 3": ("last", 3), "clear every 5": ("clear", 5),
             "clear every 10": ("clear", 10), "no picture": "none"}
    for name, price in PRICES.items():
        for cold, words in ((0, "warm cache"), (1 / 6, "1 call in 6 cold")):
            print(f"\n{name}, input for 100 turns in chats of 10, 200 tokens a turn, {words}\n\n| Size | " + " | ".join(rules) + " |\n|" + "---|" * (len(rules) + 1))
            for size in SIZES:
                picture = picture_tokens(size, price["picture"])
                print(f"| {size} | " + " | ".join(money(10 * cost(chat(10, rule, picture, 200), price, cold), price["unit"]) for rule in rules.values()) + " |")
    price = PRICES["gpt-6.3-astra"]
    print("\nOne picture opened again with view_image at turn 10: " + ", ".join(f"{s} px {money(reopening(picture_tokens(s), 200, price, 10), '$')}" for s in SIZES))


def check(results):
    """Rebuilds each chat that was sent from its own word counts, and compares what the script says with what was billed."""
    print("| Chat | Rule | Input, script | Input, reported | Off | Cached, script | Cached, reported | Off |\n|---|---|---|---|---|---|---|---|")
    for line in (questions.raw(results) / "answers.jsonl").read_text().splitlines():
        record = json.loads(line)
        step, name, _, arm, number = record["id"].split("/")
        if step != "chats" or record.get("error"):
            continue
        size, rule = int(arm.split("-")[0]), arm.split("-")[2]
        used = [t["requests"][0]["usage"] for t in record["turns"]]
        picture, prefix = picture_tokens(size), None
        # Words in front of the picture are the same in every arm; answers come back as the output the model reported.
        requests, first = [], used[0]["inputTokens"] - picture
        words = 90
        prefix = first - words
        for now in range(1, len(used) + 1):
            pieces = [("prefix", prefix)]
            for turn in range(1, now + 1):
                pieces.append((f"words {turn}", words))
                pieces.append((f"note {turn}", NOTE) if rule == "swap" and turn < now else (f"picture {turn}", picture))
                if turn < now:
                    pieces.append((f"answer {turn}", used[turn - 1]["outputTokens"]))
            requests.append(pieces)
        mine = tokens(requests)
        said, told = sum(n + c for n, c in mine), sum(u["inputTokens"] for u in used)
        cached, really = sum(c for _, c in mine), sum(u["cachedInputTokens"] for u in used)
        print(f"| {name} {size} px, round {number} | {rule} | {said:,.0f} | {told:,} | {100 * (said / told - 1):+.1f}% | {cached:,.0f} | {really:,} | {100 * (cached / max(really, 1) - 1):+.1f}% |")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("what", nargs="?", choices=("tables", "check"), default="tables")
    parser.add_argument("results", nargs="?", type=Path)
    options = parser.parse_args()
    check(options.results) if options.what == "check" else tables()
