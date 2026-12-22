"""The screens, their questions, and which of them may be looked at before the end.

    PRIVATE/real/screens.json          20 screens of the founder's Mac                    ┐
    screens/made/screens.json          20 created screens                                │ split.json says
    screens/drawn/screens.json         the 8 flat ones of the eval of 28 November        │ which part each is in
    screens/large/screens-large.json   8 screens of a 5K and an ultrawide display        ┘

PRIVATE is outside the repository, so pictures of a person's screen and the answers about them are never
committed, and every checkout on this Mac finds them.
"""

import json
from pathlib import Path
import random

HERE = Path(__file__).resolve().parent
PRIVATE = Path.home() / ".oko/benchmarks/screenshot-size"
SOURCES = {"real": PRIVATE / "real/screens.json", "made": "screens/made/screens.json",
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


def raw(results):
    """The answers, the pictures that were sent and the full sheet of one run."""
    return PRIVATE / "results" / Path(results).name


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
