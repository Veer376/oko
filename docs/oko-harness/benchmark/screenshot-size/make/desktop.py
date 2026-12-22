"""The Mac around a window: wallpaper, menu bar, Dock, windows behind, and the marks that say where things are.

    layout(c, w, h) ─► Window(app, title, menus, html)         one app, filled with made-up content
         │   c.read(...)  asks for a value;  c.q("r1") marks the text that holds it
         │   c.point(...) asks for a place;  c.q("p1") marks the target, c.g("p1") the things beside it
         ▼
    page(...) ─► one HTML page: wallpaper < Stage Manager strip < windows behind < main window < menu bar < Dock
         ▼
    chrome.py renders it and reads every mark's rectangle back from the page itself
"""

from dataclasses import dataclass, field
from html import escape
import json
from pathlib import Path
import random
import re

HERE = Path(__file__).resolve().parent
ICONS = json.loads((HERE / "icons.json").read_text())
CSS = (HERE / "desktop.css").read_text()

FIRST = ("Mara Theo Ines Oskar Lena Ravi Noor Felix Priya Jonas Amara Hugo Selin Milo Freya Kofi Tessa Emil Yara Bruno "
         "Anouk Dario Signe Malik Petra Ivo Zadie Lars Naomi Caspar").split()
LAST = ("Lindqvist Okafor Marchetti Dunmore Kaur Halvorsen Petrov Achterberg Nakata Ferreira Whitlock Szabo Olsen Brandt "
        "Moreau Castellan Iyer Rowntree Vance Tamura Sorensen Abidi Kessler Fontaine Quill Marlow").split()
PLACES = ("Harbour Lane, Mill Street, Quarry Road, Orchard Row, Station Square, Linden Avenue, Canal Walk, Foundry Lane, "
          "Observatory Hill, Tanner's Yard, Cobalt Street, Fern Close").split(", ")


def icon(name, size=16, stroke=1.8, style=""):
    return (f'<svg class="ic" width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" '
            f'stroke-width="{stroke}" stroke-linecap="round" stroke-linejoin="round" style="{style}">{ICONS[name]}</svg>')


@dataclass
class Window:
    app: str
    title: str
    menus: list
    html: str


@dataclass
class Content:
    """Random but fixed content for one window, and the questions asked about it."""
    seed: int
    dark: bool
    photos: dict
    icons: dict
    prefix: str = ""
    questions: list = field(default_factory=list)
    menu_target: str = ""      # a menu title or a status icon that a question points at

    def __post_init__(self):
        self.rng = random.Random(self.seed)

    # Marks inside the HTML.
    def q(self, key): return f' data-q="{self.prefix}{key}"'
    def g(self, key): return f' data-g="{self.prefix}{key}"'

    def read(self, key, ask, *accept):
        self.questions.append({"id": self.prefix + key, "kind": "read", "ask": ask, "accept": [str(a) for a in accept]})

    def point(self, key, size, ask):
        self.questions.append({"id": self.prefix + key, "kind": "point", "size": size, "ask": ask})

    # Made-up values.
    def pick(self, items): return self.rng.choice(list(items))
    def some(self, items, count): return self.rng.sample(list(items), count)
    def int(self, low, high): return self.rng.randint(low, high)
    def person(self): return f"{self.pick(FIRST)} {self.pick(LAST)}"
    def people(self, count):
        return [f"{a} {b}" for a, b in zip(self.some(FIRST, count), self.some(LAST, count))]
    def money(self, low, high): return f"{self.int(low, high):,}.{self.int(0, 99):02d}"
    def time(self, low=7, high=21): return f"{self.int(low, high):02d}:{self.int(0, 59):02d}"
    def code(self, length=6): return "".join(self.rng.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(length))
    def hexes(self, length): return "".join(self.rng.choice("0123456789abcdef") for _ in range(length))
    def photo(self, name=None): return self.photos[name or self.pick(self.photos)].as_uri()
    def pic(self, name=None, style="", cls="", mark=""):
        x, y = self.int(0, 100), self.int(0, 100)
        return f'<div class="pic {cls}"{mark} style="background-image:url({self.photo(name)});background-position:{x}% {y}%;{style}"></div>'
    def face(self, name, size=28):
        hue = (sum(map(ord, name)) * 37) % 360
        letters = "".join(part[0] for part in name.split()[:2])
        return (f'<span class="face" style="width:{size}px;height:{size}px;font-size:{size * .38:.0f}px;'
                f'background:linear-gradient(140deg,hsl({hue} 62% 62%),hsl({(hue + 40) % 360} 58% 42%))">{letters}</span>')
    def words(self, count, bank=None):
        return " ".join(self.rng.choice(bank or PROSE) for _ in range(count))


PROSE = ("the river had moved again by morning and nobody in the valley could say when it began although the older farmers "
         "kept a count of the stones along the bank which is how they knew that the water now stood a full metre closer to "
         "the road than it did last spring when the survey team from the coast came to measure soil salt wind pressure and "
         "the slow drift of sand across the lower fields").split()


def sentence(c, count):
    text = c.words(count)
    return text[0].upper() + text[1:] + "."


def menu_bar(window, c, clock, battery):
    status = [("battery-medium", "battery"), ("wifi", "Wi-Fi"), ("search", "Spotlight search"), ("sliders-horizontal", "Control Centre")]
    extra = [("bluetooth", "Bluetooth"), ("volume-2", "sound"), ("headphones", "headphones"), ("moon", "Focus moon"),
             ("cloud", "cloud sync"), ("shield", "VPN shield"), ("clipboard", "clipboard"), ("timer", "timer")]
    marks = lambda name: c.q("p3") + c.g("p3") if c.menu_target == name else (c.g("p3") if c.menu_target else "")
    left = "".join(f'<span class="m"{marks(name)}>{escape(name)}</span>' for name in window.menus)
    chosen = random.Random(c.seed + 5).sample(extra, 4)
    if c.menu_target and c.menu_target not in window.menus and all(c.menu_target != label for _, label in status + chosen):
        chosen[0] = next(item for item in extra if item[1] == c.menu_target)
    right = "".join(f'<span class="s"{marks(label)}>{icon(name, 15, 2)}</span>' for name, label in chosen + status)
    right = right.replace(icon("battery-medium", 15, 2), f'<small>{battery}%</small>{icon("battery-medium", 19, 1.8)}', 1)
    apple = ('<svg width="13" height="15" viewBox="0 0 13 15" fill="currentColor"><path d="M9.1 0c.1.9-.3 1.700-.8 2.300-.5.6-1.300 1.100-2.200 1-.1-.8.3-1.700.8-2.200C7.400.5 '
             '8.300.1 9.100 0zM12 5.100c-.9.500-1.500 1.400-1.500 2.500 0 1.200.7 2.200 1.800 2.600-.4 1.300-1.700 3.700-3 3.700-.8 0-1.100-.5-2.100-.5s-1.400.5-2.100.5C3.600 14 1 10.900 1 7.900 1 5.300 2.700 4 '
             '4.300 4c1 0 1.900.7 2.500.7.6 0 1.600-.8 2.800-.7.9 0 1.800.4 2.400 1.100z"/></svg>')
    return (f'<div class="menubar"><span class="apple">{apple}</span><b>{escape(window.app)}</b>{left}'
            f'<span class="gap"></span>{right}<span class="clock">{clock}</span></div>')


DOCK = ["Finder", "Safari", "Chrome", "Messages", "Mail", "Maps", "Photos", "FaceTime", "Calendar", "Notes", "Reminders",
        "Music", "Numbers", "Keynote", "Xcode", "Terminal", "Preview", "System Settings"]


def app_icon(c, name, size, mark=""):
    return f'<img class="app"{mark} src="{c.icons[name]}" width="{size}" height="{size}" alt="">'


def dock(c, running):
    tiles = "".join(f'<span class="tile">{app_icon(c, name, 46)}{"<u></u>" if name in running else ""}</span>' for name in DOCK)
    return f'<div class="dock">{tiles}<i></i><span class="tile">{app_icon(c, "Trash", 46)}</span></div>'


def stage_strip(c, windows, height, size):
    """Stage Manager's strip: the other windows, shrunk and turned towards the middle, each with its app's icon.

    windows: [(icon name, window html, width, height)]
    """
    top, gap = 58, (height - 150) / max(1, len(windows))
    cards = []
    for index, (name, html, w, h) in enumerate(windows):
        scale = min(104 / w, (gap - 34) / h)
        cards.append(f'<div class="card" style="top:{top + index * gap:.0f}px;width:{w * scale:.0f}px;height:{h * scale:.0f}px">'
                     f'<div class="window mini" style="width:{w}px;height:{h}px;transform:scale({scale:.4f})">{unmarked(html)}</div></div>'
                     f'<span class="cardicon" style="top:{top + index * gap + h * scale - 14:.0f}px">{app_icon(c, name, 30)}</span>')
    return f'<div class="strip">{"".join(cards)}</div>'


def unmarked(html):
    return re.sub(r' data-[qg]="[^"]*"', "", html)


def frame(html, box, front=True, cls=""):
    x, y, w, h = box
    return f'<div class="window {"front" if front else "behind"} {cls}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px">{html}</div>'


LIGHTS = '<span class="lights"><i></i><i></i><i></i></span>'


def bar(title="", left="", right="", cls=""):
    """A window's title bar: traffic lights, tools, title, tools."""
    return f'<div class="bar {cls}">{LIGHTS}{left}<span class="title">{title}</span><span class="gap"></span>{right}</div>'


def tool(name, mark="", size=16, cls=""):
    return f'<span class="tool {cls}"{mark}>{icon(name, size)}</span>'


def note(c, box):
    """A sticky-looking notes window that sits half behind the main one."""
    lines = "".join(f"<p>{sentence(c, c.int(6, 13))}</p>" for _ in range(16))
    return frame(bar("Notes") + f'<div class="noteback">{lines}</div>', box, False)


def shell(c, box):
    lines = "".join(f"<p>{c.hexes(7)} {c.pick(['ok', 'cached', 'skipped', 'built'])} {'/'.join(c.words(3).split())}.o {c.int(10, 990)} ms</p>" for _ in range(40))
    return frame(bar("zsh") + f'<div class="shellback">{lines}</div>', box, False, "shell")


def page(c, window, size, wallpaper, body, clock, battery, running):
    w, h = size
    return (f'<!doctype html><html class="{"dark" if c.dark else "light"}"><meta charset="utf-8"><style>{CSS}</style>'
            f'<body style="width:{w}px;height:{h}px;background-image:url({c.photo(wallpaper)})">'
            f'{body}{menu_bar(window, c, clock, battery)}{dock(c, running)}</body></html>')
