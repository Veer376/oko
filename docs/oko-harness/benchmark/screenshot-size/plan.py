"""Turns one step of the benchmark into jobs for the runner (ScreenshotSizeBenchmarkTests).

    step       questions               pictures                                rounds   effort
    choose     120 choosing            1280 1024 896 768 640, JPEG 80          1        high
    confirm    144 kept back           1280, the candidate, one step smaller   2        high
    format     60 hardest choosing     JPEG 80 60 40, WebP 80 60               1        high
    low        144 kept back           1280, the winner                        1        low
    large      48 on big displays      1280, the winner, the winner's scale    1        high
    time       "ready", 40 screens     none, 1280, the winner, 640             1        low, one at a time
    chats      2 chats of 20 turns     keep all, or a note next turn           2        low
    earlier    30 about an old screen  keep all, or a note next turn           1        low
    wait       "ready", 1 5 10 old     the winner                              15 + 1   low, one at a time

Job id:  step / screen / question / picture / round      for example  choose/real-01/r1/1024-jpeg80/1
"""

import random
import subprocess

import questions

SIZES = [1280, 1024, 896, 768, 640]
CWEBP = "/opt/homebrew/bin/cwebp"
READY = "Reply with one word: ready."
HELLO = {"ask": "Hi.", "say": "Hello!"}


def arm(size, kind="jpeg", quality=80):
    return f"{size}-{kind}{quality}" if size else "none"


def read_arm(name):
    if name == "none":
        return 0, "jpeg", 80
    size, rest = name.split("-")
    kind = rest.rstrip("0123456789")
    return int(size), kind, int(rest[len(kind):])


def scaled(winner, screen):
    """The size that keeps the winner's scale on a bigger display: pixels per point, not pixels."""
    return round(winner * screen["points"][0] / 1280)


def turn(ask, screen=None, picture=None, webp=None, say=None):
    made = {"ask": ask}
    if screen:
        size, kind, quality = read_arm(picture)
        made.update(screen=screen["name"], size=size, quality=quality / 100)
        if kind == "webp":
            made.update(file=str(ready_webp(screen, size, quality, webp)), fileType="webp")
    if say is not None:
        made["say"] = say
    return made


def job(name, turns, effort, lane="http", thread=None, keeps=True, opens=False, requests=2):
    return {"id": name, "effort": effort, "lane": lane, "thread": thread or "picture-size", "keepsPictures": keeps,
            "opensPictures": opens, "maximumRequestsPerTurn": requests, "turns": turns}


def ready_webp(screen, size, quality, folder):
    """The same smaller pixels the app would encode, written as WebP, which macOS cannot do."""
    folder.mkdir(parents=True, exist_ok=True)
    small, ready = folder / f"{screen['name']}-{size}.png", folder / f"{screen['name']}-{size}-q{quality}.webp"
    if not small.exists():
        subprocess.run(["swift", str(questions.HERE / "make/shrink.swift"), screen["png"], str(size), str(small)], check=True)
    if not ready.exists():
        subprocess.run([CWEBP, "-quiet", "-q", str(quality), str(small), "-o", str(ready)], check=True)
    return ready


def single(step, asked, arms, rounds, effort, webp=None):
    """One question, one picture, one answer. The pictures of a question follow each other, in a shuffled
    order, so a slow or bad quarter of an hour hits all of them."""
    dice, jobs = random.Random(f"{questions.SEED}/{step}"), []
    for number in range(1, rounds + 1):
        order = list(asked)
        dice.shuffle(order)
        for screen, question in order:
            mine = arms(screen) if callable(arms) else list(arms)
            dice.shuffle(mine)
            for picture in mine:
                jobs.append(job(f"{step}/{screen['name']}/{question['id']}/{picture}/{number}",
                                [HELLO, turn(question["ask"], screen, picture, webp)], effort))
    return jobs


def spread(jobs, at_once, run):
    """Sets how single questions travel, and puts a greeting for the cache in front.

        at_once 1    one after the other on one open connection, as the app asks     slower, meant to be light on the plan
        at_once 4    four separate connections, each with its own cache key          about 36 a minute, most miss the cache

    The cache holds whole requests only, so each run first sends the greeting that every question begins with:

        greeting    [Oko's rules | "Hi."]
        question    [Oko's rules | "Hi." | "Hello!" | question, picture]      the part in front is read from the cache

    With four at once 75 of the first 261 requests found it there, few at the start and over half at the end."""
    lane = "socket" if at_once == 1 else "http"
    for index, made in enumerate(jobs):
        made["thread"], made["lane"] = f"picture-size-{index % at_once}", lane
    return [job(f"warm/-/-/{index}/{run}", [{"ask": HELLO["ask"]}], jobs[0]["effort"], lane, f"picture-size-{index}", requests=1)
            for index in range(at_once)] + jobs


def every(part):
    return [(screen, question) for screen in questions.part(part) for question in screen["questions"]]


def timing(winner):
    """The same short question and answer every time; only the picture differs. A new screen each round."""
    dice, jobs = random.Random(f"{questions.SEED}/time"), []
    here = [s for s in questions.screens().values() if s["kind"] in ("real", "made")]
    dice.shuffle(here)
    for number, screen in enumerate((here * 2)[:40], 1):
        arms = list(dict.fromkeys(["none", arm(1280), arm(winner), arm(640)]))
        dice.shuffle(arms)
        jobs += [job(f"time/{screen['name']}/ready/{picture}/{number}", [turn(READY, screen, picture)], "low",
                     lane="socket", thread="picture-time", requests=1) for picture in arms]
    return jobs


def said(question):
    return f"{question['accept'][0]}."


def reading(screen):
    return [q for q in screen["questions"] if q["kind"] == "read"]


def chats(sizes):
    """Two chats of 20 turns over created screens, every turn a real request. One size each.
    On one open connection, as in the app: separate connections often miss the cache."""
    dice, jobs = random.Random(f"{questions.SEED}/chats"), []
    here = [s for s in questions.screens().values() if s["kind"] == "made"]
    for index, size in enumerate(sizes):
        order = list(here); dice.shuffle(order)
        for number in (1, 2):
            for rule in ("keep", "swap"):
                name = f"chats/chat-{index + 1}/all/{arm(size)}-{rule}/{number}"
                jobs.append(job(name, [turn(reading(s)[index]["ask"], s, arm(size)) for s in order], "low",
                                lane="socket", thread=name, keeps=rule == "keep", requests=1))
    return jobs


def earlier(winner):
    """Four turns with four screens, then a question about the first one: with its picture still there, or its note."""
    dice, jobs = random.Random(f"{questions.SEED}/earlier"), []
    here = [s for s in questions.part("confirm")]
    asked = [(s, q) for s in here for q in reading(s)]
    dice.shuffle(asked)
    for screen, question in asked[:30]:
        others = dice.sample([s for s in here if s["app"] != screen["app"]], 4)
        first = next(q for q in reading(screen) if q["id"] != question["id"])
        old = [turn(first["ask"], screen, arm(winner), say=said(first))]
        old += [turn(reading(s)[0]["ask"], s, arm(winner), say=said(reading(s)[0])) for s in others[:3]]
        last = turn(f"Go back to the first screen I showed you, the one with {screen['app']}. {question['ask']}", others[3], arm(winner))
        for rule in dice.sample(["keep", "swap"], 2):
            name = f"earlier/{screen['name']}/{question['id']}/{arm(winner)}-{rule}/1"
            jobs.append(job(name, old + [last], "low", thread=name, keeps=rule == "keep", opens=True, requests=3))
    return jobs


def waiting(winner):
    """The first word with 1, 5 and 10 pictures in the chat. The older ones are in the cache, as in a real chat;
    the newest is new each time. Round 0 fills the cache and is not counted."""
    dice, jobs = random.Random(f"{questions.SEED}/wait"), []
    here = [s for s in questions.screens().values() if s["kind"] in ("real", "made")]
    dice.shuffle(here)
    old, new = here[:9], here[9:25]
    for number, screen in enumerate(new):
        for count in dice.sample([1, 5, 10], 3):
            turns = [turn(reading(s)[0]["ask"], s, arm(winner), say=said(reading(s)[0])) for s in old[:count - 1]]
            jobs.append(job(f"wait/{screen['name']}/ready/{count}-pictures/{number}", turns + [turn(READY, screen, arm(winner))],
                            "low", lane="socket", thread=f"picture-wait-{count}", requests=1))
    return jobs


def jobs(step, effort="high", candidate=None, winner=None, hardest=None, webp=None):
    if step == "choose":
        return single(step, every("choose"), [arm(s) for s in SIZES], 1, effort)
    if step == "confirm":
        smaller = SIZES[min(SIZES.index(candidate) + 1, len(SIZES) - 1)]
        return single(step, every("confirm"), list(dict.fromkeys(map(arm, (1280, candidate, smaller)))), 2, effort)
    if step == "format":
        here = questions.screens()
        asked = [(here[s], next(q for q in here[s]["questions"] if q["id"] == i)) for s, i in hardest]
        return single(step, asked, [arm(winner, k, q) for k, q in (("jpeg", 80), ("jpeg", 60), ("jpeg", 40), ("webp", 80), ("webp", 60))],
                      1, effort, webp)
    if step == "low":
        return single(step, every("confirm"), list(dict.fromkeys([arm(1280), arm(winner)])), 1, "low")
    if step == "large":
        return single(step, every("large"), lambda s: list(dict.fromkeys([arm(1280), arm(winner), arm(scaled(winner, s))])), 1, effort)
    return {"time": lambda: timing(winner), "chats": lambda: chats([1280, winner]), "earlier": lambda: earlier(winner),
            "wait": lambda: waiting(winner)}[step]()
