"""The screens, their questions, and which of them may be looked at before the end.

    screens/real/screens.json    20 screens of the founder's Mac, only on this Mac (git-ignored)
    screens/made/screens.json    20 created screens                                        ┐ split.json
    screens/drawn/screens.json   the 8 flat ones of the eval of 28 November (24 questions) │ says which
    screens/large/screens-large.json   8 screens of a 5K and an ultrawide display          ┘ part each is in
"""

import json
from pathlib import Path
import random

HERE = Path(__file__).resolve().parent
SOURCES = {"real": "screens/real/screens.json", "made": "screens/made/screens.json",
           "drawn": "screens/drawn/screens.json", "large": "screens/large/screens-large.json"}
SPLIT = HERE / "split.json"
SEED = 20261222


def screens():
    """Every screen that is on this Mac: name -> screen, with its kind and the path of its picture."""
    found = {}
    for kind, path in SOURCES.items():
        file = HERE / path
        if not file.exists():
            continue
        for screen in json.loads(file.read_text()):
            png = file.parent / "png" / f"{screen['name']}.png"
            if png.exists():
                found[screen["name"]] = dict(screen, kind=kind, png=str(png))
    return found


def split():
    return json.loads(SPLIT.read_text())


def part(name):
    """The screens of one part of the test, in the order of the split."""
    here = screens()
    if name == "large":
        return [s for s in here.values() if s["kind"] == "large"]
    return [here[n] for n in split()[name] if n in here]


def make_split():
    """8 real and 8 created screens, and the 8 drawn ones, to choose with. The other 24 stay unseen until the end."""
    here, dice = screens(), random.Random(SEED)
    chosen, kept = [], []
    for kind in ("real", "made"):
        names = sorted(n for n, s in here.items() if s["kind"] == kind)
        dice.shuffle(names)
        chosen += sorted(names[:8]); kept += sorted(names[8:])
    chosen += sorted(n for n, s in here.items() if s["kind"] == "drawn")
    SPLIT.write_text(json.dumps({"seed": SEED, "choose": chosen, "confirm": kept}, indent=1) + "\n")


if __name__ == "__main__":
    make_split()
    for name, names in split().items():
        if name != "seed":
            print(name, len(names), "screens", sum(len(s["questions"]) for s in part(name)), "questions:", ", ".join(names))
