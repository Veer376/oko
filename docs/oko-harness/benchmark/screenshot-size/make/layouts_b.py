"""The other eleven layouts: looking, buying, filling in and drawing. Each returns a Window and asks six questions."""

from html import escape

import desktop
from desktop import LIGHTS, PLACES, Window, bar, icon, sentence, tool
from layouts_a import group


def marked(c, key, names, target, size=20, glyph=15, style=""):
    """A row of icon tools in which one is asked for and the rest stand beside it."""
    return "".join(f'<span class="tool"{c.g(key) + (c.q(key) if n == target else "")} style="width:{size}px;height:{size}px;{style}">{icon(n, glyph)}</span>' for n in names)


def map_(c, w, h):
    stops = c.some(PLACES, 6)
    walk, tram, gate, height_m = c.int(11, 58), c.int(2, 39), c.code(3), c.int(112, 689)
    rng, streets, blocks = c.rng, "", ""
    for i in range(9):
        y0, y1 = 40 + i * 78 + rng.randint(-14, 14), 40 + i * 78 + rng.randint(-60, 60)
        streets += f'<path d="M-10 {y0} C 260 {y0 + rng.randint(-40, 40)}, 520 {y1 + rng.randint(-40, 40)}, 820 {y1}" stroke-width="{rng.choice([3, 5, 9])}"/>'
        x0, x1 = 20 + i * 92 + rng.randint(-16, 16), 20 + i * 92 + rng.randint(-70, 70)
        streets += f'<path d="M{x0} -10 C {x0 + 20} 200, {x1 - 30} 430, {x1} 720" stroke-width="{rng.choice([3, 4, 8])}"/>'
    for _ in range(150):
        blocks += f'<rect x="{rng.randint(0, 800)}" y="{rng.randint(0, 680)}" width="{rng.randint(8, 34)}" height="{rng.randint(8, 26)}" transform="rotate({rng.randint(-14, 14)} 400 300)"/>'
    land, road, block, park, water = ("#ece7dc", "#ffffff", "#dcd5c6", "#bfe0b0", "#a5cdee") if not c.dark else ("#25272d", "#4a4e58", "#30333b", "#26402f", "#1c3a55")
    names, used = "", []
    for i, street in enumerate(PLACES):
        x, y = 40 + (i % 3) * 235 + rng.randint(0, 60), 70 + (i // 3) * 160 + rng.randint(0, 50)
        used.append((x, y))
        names += f'<span class="t10" style="position:absolute;left:{x}px;top:{y}px;transform:rotate({rng.randint(-12, 12)}deg);color:var(--text2);letter-spacing:.03em">{street}</span>'
    pins = ["coffee", "book-open", "train-front", "hospital", "school", "fuel", "trees", "bike"]
    spots = [(86, 178), (322, 122), (590, 250), (206, 402), (448, 330), (668, 470), (380, 548), (120, 566)]
    pinned = "".join(f'<span{c.g("p3") + (c.q("p3") if n == "hospital" else "")} style="position:absolute;left:{x}px;top:{y}px;width:22px;height:22px;border-radius:50%;display:grid;place-items:center;color:#fff;background:hsl({i * 47} 60% 48%);box-shadow:0 1px 4px rgba(0,0,0,.4)">{icon(n, 13, 2.2)}</span>' for i, (n, (x, y)) in enumerate(zip(pins, spots)))
    steps = "".join(f'<div class="row" style="gap:10px;padding:8px 4px;border-top:.5px solid var(--line)">{icon(n, 16)}<div><div class="t12">{t}</div><div class="t10 faint"{m}>{d}</div></div></div>' for n, t, d, m in [
        ("footprints", f"Walk to {stops[0]}", f"{c.int(120, 940)} m · {c.int(2, 11)} min", ""), ("train-front", f"Tram {tram} towards {stops[2]}", f"{c.int(3, 9)} stops · leaves from gate {gate}", c.q("r1")),
        ("arrow-right", f"Change at {stops[3]}", f"Wait {c.int(2, 9)} min", ""), ("footprints", f"Walk to {stops[4]}", f"{c.int(120, 940)} m · climbs to {height_m} m", c.q("r2")), ("map-pin", f"{stops[4]} 14", "You arrive", "")])
    c.read("r1", "Which gate does the tram leave from?", gate)
    c.read("r2", "On the last walk, how high does the route climb?", height_m)
    c.read("r3", "How many minutes does it take on foot, according to the row of icons at the top left?", walk)
    c.point("p1", "normal", "Point at the button that starts the route.")
    c.point("p2", "small", "Point at the compass on the map.")
    c.point("p3", "dense", "Point at the hospital on the map.")
    ways = "".join(f'<span class="btn" style="padding:0 5px;gap:3px{";background:var(--sel)" if n == "train-front" else ""}"{m}>{icon(n, 12)}<span class="t10">{t} min</span></span>' for n, t, m in [("car", c.int(60, 99), ""), ("train-front", c.int(100, 199), ""), ("bike", c.int(200, 299), ""), ("footprints", walk, c.q("r3"))])
    html = (bar(f"{stops[0]} to {stops[4]}", group(tool("chevron-left"), tool("chevron-right")), group(tool("layers"), tool("cube" if False else "eye"), tool("printer")) + tool("share"))
            + f'<div class="cols"><div class="side" style="width:292px;padding:12px"><div class="search" style="margin-bottom:6px">{icon("circle", 10)} {stops[0]}</div><div class="search" style="margin-bottom:10px">{icon("map-pin", 11)} {stops[4]} 14</div>'
            f'<div class="row" style="gap:4px;margin-bottom:12px">{ways}</div>{steps}<div style="height:12px"></div><span class="btn go"{c.q("p1")} style="width:100%;justify-content:center">Go</span></div>'
            f'<div style="flex:1;position:relative;overflow:hidden;background:{land}"><svg style="position:absolute;inset:0" width="100%" height="100%" viewBox="0 0 800 680" preserveAspectRatio="xMidYMid slice"><path d="M-20 520 C 180 440, 330 640, 520 560 S 760 420, 840 470 L 840 720 L -20 720 Z" fill="{water}"/><path d="M520 40 l170 24 l30 130 l-150 40 l-80 -90 Z" fill="{park}"/><g fill="{block}">{blocks}</g><g fill="none" stroke="{road}">{streets}</g>'
            f'<path d="M96 190 C 200 260, 300 240, 332 134 S 520 200, 600 262 S 600 420, 458 342" fill="none" stroke="#2f7bff" stroke-width="6" stroke-linecap="round" stroke-dasharray="1 0"/></svg>{names}{pinned}'
            f'<div style="position:absolute;right:14px;top:14px;display:flex;flex-direction:column;gap:6px"><span class="tool"{c.q("p2") + c.g("p2")} style="background:var(--bar);width:24px;height:24px">{icon("compass", 15)}</span><span class="tool"{c.g("p2")} style="background:var(--bar);width:24px;height:24px">{icon("plus", 15)}</span><span class="tool"{c.g("p2")} style="background:var(--bar);width:24px;height:24px">{icon("minus", 15)}</span></div>'
            f'<div class="t9 faint" style="position:absolute;left:10px;bottom:7px">Map sheet {c.int(100, 999)}-{c.code(2)} · {c.int(100, 900)} m</div></div></div>')
    return Window("Maps", f"{stops[0]} to {stops[4]}", ["File", "Edit", "View", "Window", "Help"], html)


def video(c, w, h):
    now, length = f"{c.int(2, 19)}:{c.int(10, 59)}", f"{c.int(21, 48)}:{c.int(10, 59)}"
    channel, views, likes = c.person(), c.int(12_000, 940_000), f"{c.int(2, 94)}.{c.int(1, 9)}K"
    items = [(sentence(c, c.int(4, 8))[:-1], c.person(), f"{c.int(2, 58)}:{c.int(10, 59)}", f"{c.int(2, 940)}K views") for _ in range(7)]
    asked = c.int(1, 5)
    side = "".join(f'<div class="row" style="gap:9px;margin-bottom:9px;align-items:flex-start"><div style="position:relative">{c.pic(style="width:126px;height:71px")}<span class="t9"{c.q("r3") if i == asked else ""} style="position:absolute;right:4px;bottom:4px;background:rgba(0,0,0,.78);color:#fff;border-radius:3px;padding:0 4px">{t}</span></div>'
                   f'<div><div class="t11" style="font-weight:600;line-height:1.25">{name}</div><div class="t10 faint">{who}</div><div class="t10 faint">{v}</div></div></div>' for i, (name, who, t, v) in enumerate(items))
    c.read("r1", "At what time is the video now? Read the clock in the player.", now)
    c.read("r2", "How many views does the video have?", f"{views:,}", views)
    c.read("r3", f"In the list on the right, how long is “{items[asked][0]}”?", items[asked][2])
    c.point("p1", "normal", "Point at the Follow button.")
    c.point("p2", "small", "Point at the icon that makes the video fill the screen.")
    c.point("p3", "dense", "Point at the arrow that skips forward in the player.")
    left = "".join(f'<span class="tool"{c.g("p3") + (c.q("p3") if n == "skip-forward" else "")} style="color:#fff">{icon(n, 16)}</span>' for n in ["skip-back", "pause", "skip-forward", "volume-2"])
    right = "".join(f'<span class="tool"{c.g("p2") + (c.q("p2") if n == "maximize-2" else "")} style="color:#fff;width:20px;height:20px">{icon(n, 14)}</span>' for n in ["message-square", "settings", "airplay", "maximize-2"])
    title = "Sailing round the cape in winter" if not c.dark else "One night on the ridge"
    comments = "".join(f'<div class="row t11" style="gap:8px;margin-top:8px">{c.face(p, 22)}<b>{p}</b><span class="dim">{sentence(c, c.int(5, 11))}</span></div>' for p in c.people(3))
    html = (f'<div class="bar">{LIGHTS}{group(tool("chevron-left"), tool("chevron-right"))}<span class="gap"></span><span class="search" style="width:360px;justify-content:center">{icon("lock", 11)} watch.lantern.example</span><span class="gap"></span>{group(tool("share"), tool("plus"))}</div>'
            f'<div class="cols" style="padding:14px 18px;gap:18px"><div class="col" style="flex:1"><div style="position:relative">{c.pic("headland" if not c.dark else "ridge-desert", "width:100%;height:398px;border-radius:12px")}'
            f'<div class="row" style="position:absolute;left:0;right:0;bottom:0;height:52px;padding:14px 12px 0;gap:6px;background:linear-gradient(transparent,rgba(0,0,0,.75));border-radius:0 0 12px 12px;color:#fff">{left}<span class="t11 num"{c.q("r1")}>{now} / {length}</span><span class="gap"></span>{right}</div>'
            f'<div style="position:absolute;left:12px;right:12px;bottom:46px;height:3px;background:rgba(255,255,255,.35)"><div style="width:{c.int(18, 70)}%;height:3px;background:#ff3b30"></div></div></div>'
            f'<b style="font-size:17px;margin:12px 0 8px">{title}</b><div class="row" style="gap:9px">{c.face(channel, 32)}<div><div class="t12" style="font-weight:600">{channel}</div><div class="t10 faint">{c.int(2, 90)}.{c.int(1, 9)}K followers</div></div><span class="btn go"{c.q("p1")}>Follow</span><span class="gap"></span><span class="btn">{icon("heart", 13)} {likes}</span><span class="btn">{icon("share-2", 13)} Share</span><span class="btn">{icon("download", 13)}</span></div>'
            f'<div style="background:var(--bg2);border-radius:9px;padding:9px 12px;margin-top:10px"><div class="t11"{c.q("r2")} style="font-weight:600">{views:,} views · {c.int(2, 28)} {c.pick(["Oct", "Nov"])} 2026</div><div class="t11 dim">{sentence(c, 24)}</div></div>{comments}</div><div style="width:330px">{side}</div></div>')
    return Window("Safari", title, ["File", "Edit", "View", "History", "Bookmarks", "Window", "Help"], html)


def shop(c, w, h):
    kinds = ["Desk lamp", "Oak stool", "Wool rug", "Wall clock", "Reading chair", "Tea kettle", "Side table", "Linen throw", "Plant stand", "Coat rack"]
    drawn = {"Desk lamp": "lamp", "Oak stool": "table", "Wool rug": "square", "Wall clock": "clock", "Reading chair": "armchair", "Tea kettle": "coffee", "Side table": "table", "Linen throw": "layers", "Plant stand": "trees", "Coat rack": "umbrella"}
    goods = [(name, c.money(18, 640), c.int(3, 980), f"{c.int(1, 40)} left", c.code(6)) for name in c.some(kinds, 8)]
    price, votes, sku, heart, basket = *c.some(range(8), 4), c.int(3, 9)
    cards = "".join(f'<div style="border:.5px solid var(--line);border-radius:11px;padding:9px;background:var(--bg)"><div style="position:relative;height:138px;border-radius:7px;display:grid;place-items:center;color:hsl({i * 47} 34% 42%);background:linear-gradient(150deg,hsl({i * 47} 38% 88%),hsl({i * 47 + 30} 30% 74%))">{icon(drawn[n], 74, 1.1)}'
                    f'<span{c.g("p3") + (c.q("p3") if i == heart else "")} style="position:absolute;right:7px;top:7px;width:22px;height:22px;border-radius:50%;background:rgba(255,255,255,.85);color:#444;display:grid;place-items:center">{icon("heart", 13)}</span></div>'
                    f'<div class="row" style="margin-top:7px"><b class="t12">{n}</b><span class="gap"></span><span class="t12"{c.q("r1") if i == price else ""}>€{p}</span></div>'
                    f'<div class="row t10 faint">{icon("star", 10)}<span style="padding-left:4px"{c.q("r2") if i == votes else ""}>4.{c.int(1, 9)} ({v} reviews)</span><span class="gap"></span><span>{s}</span></div><div class="t9 faint"{c.q("r3") if i == sku else ""}>Item {code}</div></div>' for i, (n, p, v, s, code) in enumerate(goods))
    c.read("r1", f"What does the {goods[price][0].lower()} cost?", goods[price][1])
    c.read("r2", f"How many reviews does the {goods[votes][0].lower()} have?", goods[votes][2])
    c.read("r3", f"What's the item code of the {goods[sku][0].lower()}? Read it exactly.", goods[sku][4])
    c.point("p1", "normal", "Point at the Under €50 filter.")
    c.point("p2", "small", "Point at the number on the shopping cart.")
    c.point("p3", "dense", f"Point at the heart on the {goods[heart][0].lower()}.")
    filters = "".join(f'<span class="btn"{c.q("p1") if n.startswith("Under") else ""} style="border-radius:13px">{n}</span>' for n in ["All", "In stock", "Under €50", "Made nearby", "Second-hand", "Sale"])
    boxes = "".join(f'<div class="row t11" style="gap:7px;height:22px">{icon("square" if c.int(0, 2) else "check", 12)}{n}<span class="gap"></span><span class="faint">{c.int(2, 90)}</span></div>' for n in ["Lighting", "Seating", "Textiles", "Tables", "Kitchen", "Garden", "Storage", "Clocks"])
    html = (f'<div class="bar">{LIGHTS}{group(tool("chevron-left"), tool("chevron-right"))}<span class="gap"></span><span class="search" style="width:360px;justify-content:center">{icon("lock", 11)} tannery-home.example</span><span class="gap"></span>{tool("share")}{tool("plus")}</div>'
            f'<div class="row" style="height:52px;padding:0 24px;gap:20px;border-bottom:.5px solid var(--line);flex:none"><b style="font:700 18px Georgia,serif">Tannery Home</b><span class="t12 dim">New</span><span class="t12 dim">Rooms</span><span class="t12 dim">Makers</span><span class="gap"></span><span class="search" style="width:200px">{icon("search", 12)} Search {c.int(1200, 9800):,} items</span>{icon("user", 17)}<span style="position:relative;width:34px;height:24px">{icon("shopping-cart", 19)}<span{c.q("p2")} class="t9" style="position:absolute;left:13px;top:-5px;width:16px;height:16px;border-radius:50%;background:#e0342c;color:#fff;display:grid;place-items:center">{basket}</span></span></div>'
            f'<div class="cols" style="padding:14px 24px;gap:20px"><div style="width:158px"><b class="t12">Department</b>{boxes}<div style="height:12px"></div><b class="t12">Price</b><div style="height:4px;border-radius:2px;background:var(--accent);margin:12px 0"></div><div class="row t10 faint"><span>€5</span><span class="gap"></span><span>€{c.int(700, 999)}</span></div></div>'
            f'<div class="col" style="flex:1"><div class="row" style="gap:7px;margin-bottom:12px">{filters}<span class="gap"></span><span class="t11 dim">Sort: newest</span></div><div style="display:grid;grid-template-columns:repeat(4,1fr);gap:12px">{cards}</div></div></div>')
    return Window("Safari", "Tannery Home", ["File", "Edit", "View", "History", "Bookmarks", "Window", "Help"], html)


def dashboard(c, w, h):
    tiles = [("Requests", f"{c.int(1, 9)}.{c.int(10, 99)}M", f"+{c.int(1, 9)}.{c.int(1, 9)}%"), ("Errors", f"0.{c.int(10, 99)}%", f"−0.{c.int(10, 99)}"), ("Slowest 1%", f"{c.int(210, 980)} ms", f"+{c.int(3, 40)} ms"), ("Cost today", f"${c.money(110, 980)}", f"−{c.int(2, 9)}%")]
    regions = ["Lisbon", "Oslo", "Osaka", "Quito", "Perth", "Cairo", "Tampa", "Delhi", "Lagos", "Turin"]
    rows = [(r, f"{c.int(10_000, 990_000):,}", f"{c.int(21, 480)} ms", f"0.{c.int(100, 999)}%", f"v{c.int(2, 9)}.{c.int(0, 30)}.{c.int(0, 9)}", c.pick(["Healthy", "Healthy", "Slow", "Paused"])) for r in regions]
    err, build, dots = c.some(range(10), 3)
    peak = c.int(700, 990)
    def line(low, high, colour):
        points = [(i * 12.4, 150 - c.int(low, high)) for i in range(48)]
        return f'<polyline fill="none" stroke="{colour}" stroke-width="1.8" points="{" ".join(f"{x:.0f},{y}" for x, y in points)}"/>'
    chart = f'<svg width="100%" height="170" viewBox="0 0 600 170" preserveAspectRatio="none">' + "".join(f'<path d="M0 {y}H600" stroke="var(--line)" stroke-width=".6"/>' for y in (20, 60, 100, 140)) + line(60, 120, "#2f7bff") + line(20, 55, "#16a37a") + line(4, 22, "#e0672c") + "</svg>"
    bars = "".join(f'<div style="flex:1;height:{c.int(14, 100)}%;background:hsl(212 80% {c.int(48, 72)}%);border-radius:2px 2px 0 0"></div>' for _ in range(24))
    c.read("r1", f"What's the error rate for {rows[err][0]}?", rows[err][3])
    c.read("r2", f"Which version runs in {rows[build][0]}?", rows[build][4], rows[build][4][1:])
    c.read("r3", "What does the small label above the line chart say the peak was?", f"{peak}")
    c.point("p1", "normal", "Point at the button that exports the data.")
    c.point("p2", "small", "Point at the refresh icon at the top.")
    c.point("p3", "dense", f"Point at the three dots at the end of the row for {rows[dots][0]}.")
    table = "".join(f'<tr>{"".join(f"<td{m}>{v}</td>" for v, m in zip(row, ["", "", "", c.q("r1") if i == err else "", c.q("r2") if i == build else "", ""]))}<td style="width:30px"><span{c.g("p3") + (c.q("p3") if i == dots else "")} style="display:inline-grid;width:20px;height:18px;place-items:center">{icon("more-horizontal", 13)}</span></td></tr>' for i, row in enumerate(rows))
    menu = "".join(f'<div class="it{" on" if n == "Overview" else ""}">{icon(g, 14)}{n}</div>' for g, n in [("home", "Overview"), ("activity", "Traffic"), ("server", "Servers"), ("database", "Storage"), ("bell", "Alerts"), ("shield", "Access"), ("credit-card", "Billing"), ("settings", "Settings")])
    html = ("<style>.dash td,.dash th{height:22.500px;font-size:11px;text-align:left;padding:0 9px;border-top:.5px solid var(--line);font-variant-numeric:tabular-nums}.dash th{color:var(--text3);font-weight:500;font-size:10px;border:0}</style>"
            f'<div class="bar">{LIGHTS}{group(tool("chevron-left"), tool("chevron-right"))}<span class="gap"></span><span class="search" style="width:360px;justify-content:center">{icon("lock", 11)} console.beacon.example</span><span class="gap"></span>{tool("plus")}</div>'
            f'<div class="cols"><div class="side" style="width:168px">{menu}</div><div class="col" style="flex:1;padding:14px 20px;gap:12px"><div class="row" style="gap:8px"><b style="font-size:17px">Overview</b><span class="t11 faint">Last 24 hours</span><span class="gap"></span>{marked(c, "p2", ["calendar", "filter", "refresh-cw", "bell"], "refresh-cw")}<span class="btn"{c.q("p1")}>{icon("download", 13)} Export</span></div>'
            f'<div style="display:grid;grid-template-columns:repeat(4,1fr);gap:11px">' + "".join(f'<div style="border:.5px solid var(--line);border-radius:10px;padding:10px 12px"><div class="t11 dim">{a}</div><div style="font-size:21px;font-weight:600">{b}</div><div class="t10" style="color:#16a37a">{d}</div></div>' for a, b, d in tiles) + "</div>"
            f'<div class="row" style="gap:11px;align-items:stretch"><div style="flex:2;border:.5px solid var(--line);border-radius:10px;padding:10px 12px"><div class="row t10 faint"><span>Answer time by region</span><span class="gap"></span><span{c.q("r3")}>peak {peak} ms at {c.time()}</span></div>{chart}</div><div style="flex:1;border:.5px solid var(--line);border-radius:10px;padding:10px 12px;display:flex;flex-direction:column"><div class="t10 faint">Requests per hour</div><div class="row" style="flex:1;align-items:flex-end;gap:3px;height:150px">{bars}</div></div></div>'
            f'<table class="dash"><tr>' + "".join(f"<th>{x}</th>" for x in ["Region", "Requests", "Answer time", "Errors", "Version", "State", ""]) + f"</tr>{table}</table></div></div>")
    return Window("Chrome", "Overview", ["File", "Edit", "View", "History", "Bookmarks", "Profiles", "Tab", "Window", "Help"], html)


def pdf(c, w, h):
    holder, policy, total = c.person(), f"{c.code(3)}-{c.int(10000, 99999)}-{c.code(2)}", c.money(1200, 9800)
    limit, days, clause = c.money(300, 990), c.int(11, 89), c.pick(["7.3", "8.2", "9.4"])
    notes = c.int(1, 9)
    para = lambda n: f'<p style="margin-bottom:9px">{sentence(c, n)} {sentence(c, n - 5)}</p>'
    c.read("r1", "What's the contract number at the top of the page? Read it exactly.", policy)
    c.read("r2", f"According to {clause}, within how many days must notice be given?", days)
    c.read("r3", "What amount is in the small footnote at the bottom of the page?", limit)
    c.point("p1", "normal", "Point at the page 4 thumbnail in the sidebar.")
    c.point("p2", "small", "Point at the highlighter in the toolbar.")
    c.point("p3", "dense", f"Point at clause {clause} on the page.")
    others = [x for x in ["7.1", "7.2", "7.3", "8.1", "8.2", "8.3", "9.1", "9.4"]]
    clauses = "".join(f'<div{c.g("p3") + (c.q("p3") if x == clause else "")} style="margin-bottom:6px"><b>{x}</b> <span{c.q("r2") if x == clause else ""}>{f"Notice must be given in writing within {days} days of the first missed delivery." if x == clause else sentence(c, c.int(12, 19))}</span></div>' for x in others)
    thumbs = "".join(f'<div style="text-align:center;margin-bottom:10px"><div{c.q("p1") if i == 3 else ""} style="width:78px;height:100px;margin:0 auto 3px;background:#fff;border:{"2px solid var(--accent)" if i == 1 else ".5px solid var(--line)"};padding:7px 6px;overflow:hidden"><div style="font:3px/1.5 Georgia,serif;color:#444">{c.words(74)}</div></div><span class="t10 faint">{i + 1}</span></div>' for i in range(5))
    html = (bar("Supply agreement.pdf", tool("sidebar"), f'<span class="t11 dim">Page 2 of {c.int(8, 24)}</span>{tool("zoom-out")}{tool("zoom-in")}{marked(c, "p2", ["pen-tool", "highlighter", "type", "message-square", "rotate-cw"], "highlighter")}<span class="search" style="width:130px">{icon("search", 12)} Search</span>')
            + f'<div class="cols"><div class="side" style="width:128px">{thumbs}</div><div style="flex:1;background:var(--bg2);padding:14px;display:flex;justify-content:center;overflow:hidden"><div style="width:640px;background:#fff;color:#222;box-shadow:0 2px 14px rgba(0,0,0,.3);padding:28px 48px;font:11px/1.45 Georgia,serif;position:relative">'
            f'<div class="row" style="font:9.500px -apple-system;color:#777"><span>SUPPLY AGREEMENT</span><span class="gap"></span><span{c.q("r1")}>No. {policy}</span></div><h2 style="font:700 18px Georgia,serif;margin:12px 0 8px">Terms agreed with {holder}</h2>{para(26)}{para(22)}<div style="border:.5px solid #bbb;margin:4px 0 12px;font:10px -apple-system">'
            + "".join(f'<div class="row" style="padding:4px 10px;border-top:.5px solid #ddd"><span>{a}</span><span class="gap"></span><span class="num">€{c.money(200, 4000)}</span></div>' for a in ["Delivery", "Storage", "Handling", "Insurance"]) + f'<div class="row" style="padding:4px 10px;border-top:1px solid #888;font-weight:700"><span>Total per quarter</span><span class="gap"></span><span>€{total}</span></div></div>{clauses}'
            f'<div{c.q("r3")} style="position:absolute;left:48px;right:48px;bottom:14px;border-top:.5px solid #aaa;padding-top:4px;font:9px Georgia,serif;color:#777"><sup>{notes}</sup> Returns above €{limit} need a second signature from the depot.</div></div></div></div>')
    return Window("Preview", "Supply agreement.pdf", ["File", "Edit", "View", "Go", "Tools", "Window", "Help"], html)


def slides(c, w, h):
    who, growth, room = c.person(), c.int(11, 89), f"{c.int(1, 9)}.{c.int(10, 49)}"
    values = [c.int(20, 98) for _ in range(6)]
    names = ["North", "Coast", "Valley", "Hills", "Island", "Port"]
    asked, thumb = c.int(0, 5), c.int(2, 5)
    minutes = c.int(3, 19)
    c.read("r1", f"What value does the chart show for {names[asked]}?", values[asked])
    c.read("r2", "In the speaker notes, who takes the questions?", who)
    c.read("r3", "What does the small source line under the chart give as the sheet number?", f"{room}")
    c.point("p1", "normal", "Point at the Play button in the toolbar.")
    c.point("p2", "small", "Point at the underline button on the right.")
    c.point("p3", "dense", f"Point at slide {thumb + 1} in the list on the left.")
    chart = "".join(f'<div style="flex:1;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;height:100%"><span class="t12"{c.q("r1") if i == asked else ""} style="color:#dfe6f5">{v}</span><div style="width:56%;height:{v * 1.75:.0f}px;border-radius:5px 5px 0 0;background:linear-gradient(#7fd4ff,#3067e8)"></div><span class="t11" style="color:#a9b6d3;padding-top:5px">{n}</span></div>' for i, (n, v) in enumerate(zip(names, values)))
    thumbs = "".join(f'<div class="row" style="gap:6px;margin-bottom:8px"><span class="t10 faint" style="width:12px">{i + 1}</span><div{c.g("p3") + (c.q("p3") if i == thumb else "")} style="width:112px;height:63px;border-radius:4px;overflow:hidden;border:{"2px solid var(--accent)" if i == 1 else ".5px solid var(--line)"};background:linear-gradient(150deg,#14213f,#26407c)">{c.pic(style="width:100%;height:100%;border-radius:0;opacity:.75") if i in (0, 4) else f"<div style=&quot;&quot; ></div><p style=\'font:600 6px -apple-system;color:#fff;padding:7px\'>{sentence(c, 4)}</p>"}</div></div>' for i in range(8))
    fonts = marked(c, "p2", ["bold", "italic", "underline", "strikethrough"], "underline", 22, 14) + marked(c, "p2", ["align-left", "align-center", "align-right", "list"], "", 22, 14)
    html = (bar("Regions, autumn", tool("sidebar"), f'<span class="btn"{c.q("p1")}>{icon("play", 12)} Play</span><span class="gap"></span>{group(*[tool(n) for n in ["table", "bar-chart-3", "type", "square", "image", "message-square"]])}{tool("share")}')
            + f'<div class="cols"><div class="side" style="width:154px">{thumbs}</div><div class="col" style="flex:1;background:var(--bg2);padding:16px 18px;gap:12px"><div style="flex:1;border-radius:4px;background:linear-gradient(150deg,#111b35,#223a72);box-shadow:0 4px 18px rgba(0,0,0,.35);padding:26px 34px;color:#fff;display:flex;flex-direction:column"><div style="font-size:25px;font-weight:700">The coast grew by {growth}%</div><div class="t12" style="color:#a9b6d3;margin:4px 0 12px">{sentence(c, 13)}</div><div class="row" style="flex:1;align-items:flex-end;gap:8px">{chart}</div><div class="t9"{c.q("r3")} style="color:#7f8fb5;padding-top:9px">Source: field survey, sheet {room}, December 2026</div></div>'
            f'<div style="height:118px;border-radius:8px;background:var(--bg);border:.5px solid var(--line);padding:10px 14px"><div class="t10 faint">Speaker notes · {minutes} min</div><div class="t12" style="line-height:1.5"{c.q("r2")}>{sentence(c, 18)} {who} takes the questions. {sentence(c, 10)}</div></div></div>'
            f'<div style="width:214px;border-left:.5px solid var(--line);padding:14px"><b class="t12">Text</b><div class="search" style="margin:9px 0">SF Pro Display</div><div class="row" style="gap:3px;flex-wrap:wrap">{fonts}</div>' + "".join(f'<div class="row t11" style="height:28px"><span class="dim">{a}</span><span class="gap"></span><span>{b}</span></div>' for a, b in [("Size", f"{c.int(18, 64)} pt"), ("Spacing", f"{c.int(80, 140)}%"), ("Before", f"{c.int(0, 24)} pt"), ("After", f"{c.int(0, 24)} pt"), ("Columns", "1"), ("Shadow", "Off")]) + "</div></div>")
    return Window("Keynote", "Regions, autumn", ["File", "Edit", "Insert", "Slide", "Format", "Arrange", "View", "Play", "Window", "Help"], html)


def music(c, w, h):
    first = ["Glass", "Paper", "Slow", "Northern", "Hollow", "Second", "Amber", "Quiet", "Broken", "Long", "Silver", "Late", "Open", "Salt", "Winter", "Half"]
    second = ["Harbour", "Lanterns", "Weather", "Letters", "Engines", "Summer", "Rooms", "Signals", "Orchard", "Bridges", "Hours", "Rivers", "Maps", "Fires", "Windows", "Stairs"]
    songs = [(f"{a} {b}", c.person(), f"{a} {c.pick(second)}", f"{c.int(2, 7)}:{c.int(10, 59)}", c.int(3, 990)) for a, b in zip(c.some(first, 16), c.some(second, 16))]
    length, plays, heart = c.some(range(1, 16), 3)
    now, left = f"{c.int(0, 2)}:{c.int(10, 59)}", f"-{c.int(1, 3)}:{c.int(10, 59)}"
    c.read("r1", f"How long is {songs[length][0]}?", songs[length][3])
    c.read("r2", f"How many times was {songs[plays][0]} played?", songs[plays][4])
    c.read("r3", "How much time is left in the song that's playing?", left[1:])
    c.point("p1", "normal", "Point at the Shuffle button above the song list.")
    c.point("p2", "small", "Point at the repeat icon in the player at the top.")
    c.point("p3", "dense", f"Point at the heart next to {songs[heart][0]}.")
    rows = "".join(f'<div class="row t11" style="height:28px;border-top:.5px solid var(--line);{"background:var(--sel)" if i == 0 else ""}"><span class="faint" style="width:30px;text-align:center">{i + 1}</span><span style="width:232px">{n}</span><span class="dim" style="width:180px">{a}</span><span class="dim" style="width:190px">{al}</span><span class="dim num" style="width:62px;text-align:right"{c.q("r2") if i == plays else ""}>{p}</span><span class="gap"></span><span{c.g("p3") + (c.q("p3") if i == heart else "")} style="width:20px;height:18px;margin-right:3px;display:grid;place-items:center;color:{"#fa2d55" if i % 3 == 0 else "var(--text3)"}">{icon("heart", 12)}</span><span class="dim num" style="width:52px;text-align:right;padding-right:12px"{c.q("r1") if i == length else ""}>{t}</span></div>' for i, (n, a, al, t, p) in enumerate(songs))
    menu = "".join(f'<div class="it{" on" if n == "Songs" else ""}">{icon(g, 14)}{n}</div>' for g, n in [("search", "Search"), ("home", "Home"), ("radio", "Radio"), ("clock", "Recently Added"), ("mic", "Artists"), ("music", "Songs"), ("layout-grid", "Albums")])
    html = (f'<div class="bar" style="background:color-mix(in srgb,var(--bg) 45%,transparent)">{LIGHTS}<span class="gap"></span>{marked(c, "p2", ["shuffle", "skip-back", "pause", "skip-forward", "repeat"], "repeat")}<div class="row" style="width:400px;height:36px;margin:0 10px;border-radius:7px;background:var(--hover);gap:9px;padding-right:10px">{c.pic("coast-dusk", "width:36px;height:36px")}<span class="t9 faint num">{now}</span><div style="flex:1;text-align:center"><div class="t11" style="font-weight:600">{songs[0][0]}</div><div class="t10 faint">{songs[0][1]} — {songs[0][2]}</div></div><span class="t9 faint num"{c.q("r3")}>{left}</span></div>{tool("volume-2")}{tool("list-music")}{tool("airplay")}<span class="gap"></span></div>'
            f'<div class="cols"><div class="side" style="width:186px">{menu}<h6>Playlists</h6>' + "".join(f'<div class="it">{icon("list-music", 14)}{n}</div>' for n in ["Kitchen", "Night bus", "Running", "Rainy Sunday", "For the drive", "Focus"]) + f'</div><div class="col" style="flex:1;padding:14px 18px;background:color-mix(in srgb,var(--bg) 74%,transparent)"><div class="row" style="gap:14px;margin-bottom:12px">{c.pic("lake", "width:124px;height:124px;border-radius:10px")}<div><div style="font-size:21px;font-weight:700">Rainy Sunday</div><div class="t11 dim">{len(songs)} songs, {c.int(48, 92)} minutes</div><div class="t11 faint" style="margin:4px 0 12px;max-width:360px">{sentence(c, 15)}</div><div class="row" style="gap:8px"><span class="btn go">{icon("play", 12)} Play</span><span class="btn"{c.q("p1")}>{icon("shuffle", 12)} Shuffle</span></div></div></div>{rows}</div></div>')
    return Window("Music", "Songs", ["File", "Edit", "Song", "View", "Controls", "Account", "Window", "Help"], html)


def form(c, w, h):
    name, case, born, plate = c.person(), f"{c.code(2)}{c.int(100000, 999999)}", f"{c.int(1, 28):02d}.{c.int(1, 12):02d}.{c.int(1955, 2004)}", f"{c.code(3)} {c.int(100, 999)}"
    left_min = c.int(11, 48)
    def field(label, value, mark="", wide=1): return f'<div style="flex:{wide}"><div class="t10 dim" style="margin-bottom:3px">{label}</div><div class="row t12"{mark} style="height:28px;border:1px solid var(--line);border-radius:6px;padding:0 9px;background:var(--bg)">{value}</div></div>'
    options = ["Car", "Van", "Motorbike", "Trailer", "Bicycle", "None"]
    picked, asked = c.some(range(6), 2)
    radios = "".join(f'<span class="row t12" style="gap:6px;width:112px"><span{c.g("p3") + (c.q("p3") if i == asked else "")} style="width:14px;height:14px;border-radius:50%;border:{"4.500px solid var(--accent)" if i == picked else "1px solid var(--text3)"};background:var(--bg)"></span>{n}</span>' for i, n in enumerate(options))
    c.read("r1", "What's the reference number at the top right? Read it exactly.", case)
    c.read("r2", "What's written in the number plate field?", plate)
    c.read("r3", "How many minutes are left before the form times out?", left_min)
    c.point("p1", "normal", "Point at the Save and continue button.")
    c.point("p2", "small", "Point at the question mark next to Permit zone.")
    c.point("p3", "dense", f"Point at the round button in front of {options[asked]}.")
    steps = "".join(f'<div class="row t12" style="gap:9px;height:34px;color:{"var(--text)" if i == 1 else "var(--text2)"}"><span class="t10" style="width:20px;height:20px;border-radius:50%;display:grid;place-items:center;background:{"var(--accent);color:#fff" if i <= 1 else "var(--hover)"}">{icon("check", 11, 3) if i == 0 else i + 1}</span>{n}</div>' for i, n in enumerate(["About you", "Vehicle and address", "Documents", "Payment", "Check and send"]))
    html = (f'<div class="bar">{LIGHTS}{group(tool("chevron-left"), tool("chevron-right"))}<span class="gap"></span><span class="search" style="width:360px;justify-content:center">{icon("lock", 11)} permits.rivermouth.example</span><span class="gap"></span>{tool("share")}</div>'
            f'<div class="row" style="height:48px;padding:0 40px;background:#173a5e;color:#fff;flex:none"><b style="font-size:15px">Rivermouth Council</b><span class="t12" style="padding-left:18px;opacity:.8">Parking permits</span><span class="gap"></span><span class="t10" style="opacity:.75"{c.q("r1")}>Reference {case}</span></div>'
            f'<div class="cols" style="padding:22px 40px;gap:38px"><div style="width:206px">{steps}<div class="t10 faint" style="margin-top:14px"{c.q("r3")}>For your safety this form closes in {left_min} minutes.</div></div><div class="col" style="flex:1;gap:14px"><div><div style="font-size:21px;font-weight:700">Vehicle and address</div><div class="t12 dim">{sentence(c, 14)}</div></div>'
            f'<div class="row" style="gap:14px">{field("Full name", name)}{field("Date of birth", born)}{field("Phone", f"0{c.int(100, 999)} {c.int(100000, 999999)}")}</div><div class="row" style="gap:14px">{field("Street", c.pick(PLACES), wide=2)}{field("House", c.int(2, 180))}{field("Postcode", c.code(5))}</div><div class="row" style="gap:14px">{field("Number plate", plate, c.q("r2"))}{field("Make and model", c.pick(["Peugeot 208", "Skoda Fabia", "Fiat Doblo"]))}'
            f'<div style="flex:1"><div class="row t10 dim" style="height:16px;gap:4px">Permit zone <span{c.q("p2")} style="width:16px;height:16px;display:grid;place-items:center">{icon("help-circle", 14)}</span></div><div class="row t12" style="height:28px;border:1px solid var(--line);border-radius:6px;padding:0 9px">Zone {c.code(1)}{c.int(1, 9)}<span class="gap"></span>{icon("chevron-down", 13)}</div></div></div>'
            f'<div><div class="t10 dim" style="margin-bottom:7px">What do you park?</div><div class="row">{radios}</div></div><div><div class="t10 dim" style="margin-bottom:3px">Anything we should know?</div><div class="t12" style="height:92px;border:1px solid var(--line);border-radius:6px;padding:8px 10px;background:var(--bg)">{sentence(c, 26)}</div></div>'
            f'<div class="t11 dim row" style="gap:7px">{icon("square", 13)} I have read the parking rules of {c.int(2, 28)} November 2026</div><div class="row" style="gap:10px"><span class="btn">Back</span><span class="btn go"{c.q("p1")}>Save and continue</span><span class="gap"></span><span class="t11 faint">Saved at {c.time()}</span></div></div></div>')
    return Window("Safari", "Parking permits", ["File", "Edit", "View", "History", "Bookmarks", "Window", "Help"], html)


def design(c, w, h):
    x, y, colour, layers = c.int(101, 980), c.int(101, 980), c.hexes(6).upper(), c.some(["Header", "Hero photo", "Price tag", "Badge", "Buttons", "Footer", "Avatar", "Search bar", "Tab bar", "Map card", "Rating", "Toggle"], 11)
    hidden, zoom, corner = c.int(1, 9), c.int(51, 189), c.int(11, 39)
    c.read("r1", "What's the X position of the selected layer?", x)
    c.read("r2", "What's the fill colour code? Read it exactly.", colour)
    c.read("r3", "At what zoom is the drawing shown?", zoom)
    c.point("p1", "normal", "Point at the Prototype tab on the right.")
    c.point("p2", "small", "Point at the pen in the toolbar.")
    c.point("p3", "dense", f"Point at the eye icon of the {layers[hidden]} layer.")
    tree = "".join(f'<div class="it{" on" if i == 0 else ""}" style="height:23px;font-size:11px;padding-left:{8 + (i % 3) * 9}px">{icon(["layers", "image", "type", "square"][i % 4], 12)}{n}<span class="n"{c.g("p3") + (c.q("p3") if i == hidden else "")} style="width:18px;height:18px;display:grid;place-items:center">{icon("eye", 12)}</span></div>' for i, n in enumerate(layers))
    def phone(left, body, mark=""): return f'<div style="position:absolute;left:{left}px;top:52px;width:206px;height:446px;border-radius:26px;overflow:hidden;background:var(--bg);box-shadow:0 8px 26px rgba(0,0,0,.28);outline:{mark or "0"}">{body}</div>'
    one = c.pic("headland-warm", "width:100%;height:210px;border-radius:0") + f'<div style="padding:12px"><b style="font-size:15px">{c.pick(PLACES)}</b><div class="t10 dim" style="margin:5px 0 9px">{sentence(c, 13)}</div><span class="btn go" style="width:100%;justify-content:center">Book a table</span>' + "".join(f'<div class="row t10" style="height:26px;border-top:.5px solid var(--line);margin-top:{7 if not i else 0}px"><span>{a}</span><span class="gap"></span><span class="dim">{c.time()}</span></div>' for i, a in enumerate(["Lunch", "Dinner", "Late"])) + "</div>"
    two = '<div style="padding:26px 12px">' + "".join(f'<div class="row" style="gap:8px;margin-bottom:9px">{c.pic(style="width:62px;height:52px")}<div><div class="t11" style="font-weight:600">{c.pick(PLACES)}</div><div class="t9 faint">{c.int(1, 9)}.{c.int(1, 9)} km · €{c.int(12, 48)}</div></div></div>' for _ in range(6)) + "</div>"
    fields = "".join(f'<div class="row t11" style="width:50%;height:27px;gap:7px"><span class="faint" style="width:14px">{a}</span><span class="num"{m}>{b}</span></div>' for a, b, m in [("X", x, c.q("r1")), ("Y", y, ""), ("W", 206, ""), ("H", 446, ""), ("R", f"{c.int(0, 359)}°", ""), ("C", corner, "")])
    html = (f'<div class="bar">{LIGHTS}{marked(c, "p2", ["mouse-pointer-2", "layout-grid", "square", "pen-tool", "type", "hand", "message-circle"], "pen-tool", 22, 15)}<span class="gap"></span><b class="t12">Table booking</b><span class="t11 faint">Draft {c.int(2, 40)}</span><span class="gap"></span><span class="t11 dim num"{c.q("r3")}>{zoom}%</span><span class="btn go">Share</span></div>'
            f'<div class="cols"><div class="side" style="width:186px"><h6>Pages</h6><div class="it on">{icon("file", 13)}Booking</div><div class="it">{icon("file", 13)}Old ideas</div><h6>Layers</h6>{tree}</div>'
            f'<div style="flex:1;position:relative;overflow:hidden;background:{"#e4e4e9" if not c.dark else "#141416"};background-image:radial-gradient(circle,rgba(128,128,128,.35) .8px,transparent .9px);background-size:16px 16px">{phone(28, one, "2px solid #3d8bff")}{phone(266, two)}{phone(504, c.pic("ridge", "width:100%;height:446px;border-radius:0"))}<span class="t10" style="position:absolute;left:28px;top:32px;color:#3d8bff">Table page</span><span class="t10 faint" style="position:absolute;left:266px;top:32px">Results</span><span class="t10 faint" style="position:absolute;left:504px;top:32px">Welcome</span></div>'
            f'<div style="width:212px;border-left:.5px solid var(--line);padding:12px 14px"><div class="row t11" style="gap:16px;height:28px"><b>Design</b><span class="dim" style="padding:3px 6px"{c.q("p1")}>Prototype</span><span class="dim">Code</span></div><div style="display:flex;flex-wrap:wrap;border-top:.5px solid var(--line);padding-top:6px">{fields}</div><div style="border-top:.5px solid var(--line);margin-top:8px;padding-top:9px"><b class="t11">Fill</b><div class="row t11" style="gap:8px;height:28px"><span style="width:16px;height:16px;border-radius:4px;background:#{colour};border:.5px solid var(--line)"></span><span class="mono"{c.q("r2")}>{colour}</span><span class="gap"></span><span class="dim">{c.int(40, 100)}%</span></div></div>'
            + "".join(f'<div style="border-top:.5px solid var(--line);padding:9px 0"><div class="row t11"><b>{a}</b><span class="gap"></span>{icon("plus", 12)}</div><div class="t10 dim" style="margin-top:5px">{b}</div></div>' for a, b in [("Stroke", f"Inside · {c.int(1, 4)} px"), ("Shadow", f"0 · {c.int(4, 16)} · {c.int(18, 44)} · 28%"), ("Export", "PNG · 2x")]) + "</div></div>")
    return Window("Freeform", "Table booking", ["File", "Edit", "Object", "Arrange", "View", "Window", "Help"], html)


def tabs(c, w, h):
    names = [("mail", "Inbox"), ("file-text", "Minutes"), ("calendar", "Planner"), ("cloud", "Weather"), ("bug", "Issue 3"), ("map", "Route"), ("credit-card", "Bills"), ("newspaper", "Dispatch"), ("music", "Radio"), ("table", "Stock"), ("camera", "Photos"), ("train-front", "Trains"), ("book", "Library")]
    count, times, delays = c.int(11, 980), [c.time(5, 22) for _ in range(13)], [c.int(0, 38) for _ in range(13)]
    towns = c.some(["Penrith", "Oxenholme", "Carnforth", "Settle", "Whitby", "Malton", "Hexham", "Alnmouth", "Berwick", "Kendal", "Skipton", "Morpeth", "Haltwhistle", "Appleby", "Grange"], 13)
    platforms = [f"{c.int(1, 12)}{c.pick('ABCD')}" for _ in range(13)]
    plat, late, star = c.some(range(13), 3)
    strip = "".join(f'<span class="row t11"{c.g("p3") + (c.q("p3") if n == "Bills" else "")} style="flex:1;min-width:0;height:30px;gap:5px;padding:0 7px;border-radius:9px 9px 0 0;{"background:var(--bg);font-weight:600" if n == "Trains" else "color:var(--text2)"}">{icon(g, 12)}<span style="overflow:hidden;white-space:nowrap">{n}{f" ({count})" if n == "Inbox" else ""}</span></span>' for g, n in names)
    c.read("r1", f"Which platform does the train to {towns[plat]} leave from?", platforms[plat])
    c.read("r2", f"How many minutes late is the train to {towns[late]}?", delays[late])
    code = c.code(5)
    c.read("r3", "What's the board number in the small line at the bottom of the page? Read it exactly.", code)
    c.point("p1", "normal", "Point at the Arrivals button.")
    c.point("p2", "small", "Point at the star in the address bar.")
    c.point("p3", "dense", "Point at the Bills tab.")
    rows = "".join(f'<div class="row t13" style="height:33px;border-top:.5px solid var(--line)"><span class="num" style="width:84px;font-weight:600">{t}</span><span style="width:210px">{town}</span><span class="t12 dim" style="width:220px">via {c.pick(towns)}</span><span class="t12" style="width:110px"{c.q("r1") if i == plat else ""}>Platform {p}</span><span class="t11" style="color:{"#d0452f" if d else "#16a37a"}"{c.q("r2") if i == late else ""}>{f"{d} min late" if d else "0 min late"}</span><span class="gap"></span><span class="t10 faint">{c.int(2, 11)} cars · train {c.int(1000, 9999)}</span></div>' for i, (t, town, p, d) in enumerate(zip(sorted(times), towns, platforms, delays)))
    marks = "".join(f'<span class="t11 dim row" style="gap:5px">{icon("folder" if i % 3 == 0 else "globe", 12)}{n}</span>' for i, n in enumerate(["Work", "Recipes", "Allotment", "Forms", "Reading list", "Travel", "Tools", "School", "House"]))
    html = (f'<div class="row" style="height:40px;flex:none;padding:8px 10px 0 14px;gap:3px;background:var(--hover);align-items:flex-end"><span style="padding-bottom:9px">{LIGHTS}</span>{strip}<span class="tool">{icon("plus", 14)}</span></div>'
            f'<div class="row" style="height:38px;flex:none;gap:7px;padding:0 12px">{tool("arrow-left")}{tool("arrow-right")}{tool("rotate-cw")}<span class="row t12" style="flex:1;height:27px;border-radius:14px;background:var(--hover);padding:0 6px 0 12px;gap:7px">{icon("lock", 11)}departures.northline.example/today<span class="gap"></span>{marked(c, "p2", ["zoom-in", "languages", "star"], "star")}</span>{tool("download")}{tool("user")}{tool("more-vertical")}</div>'
            f'<div class="row" style="height:28px;gap:16px;padding:0 16px;border-bottom:.5px solid var(--line);flex:none">{marks}</div><div class="col" style="flex:1;padding:18px 34px 12px"><div class="row" style="gap:8px;margin-bottom:12px"><b style="font-size:22px">Northline departures</b><span class="gap"></span><span class="btn" style="background:var(--sel)">Departures</span><span class="btn"{c.q("p1")}>Arrivals</span><span class="btn">Map</span></div>{rows}<span class="gap"></span><div class="t9 faint"{c.q("r3")}>Board {code} · refreshed {c.time()} · times may change at short notice</div></div>')
    return Window("Chrome", "Northline departures", ["File", "Edit", "View", "History", "Bookmarks", "Profiles", "Tab", "Window", "Help"], html)


def crowded(c, width, height):
    """A desktop nobody tidied: four windows on top of each other, two notifications and a small player."""
    import layouts_a
    back = layouts_a.mail(desktop.Content(c.seed + 1, c.dark, c.photos, c.icons, "back-"), 780, 540)
    middle = layouts_a.spreadsheet(desktop.Content(c.seed + 2, c.dark, c.photos, c.icons, "mid-"), 700, 470)
    tasks = [(f"{c.pick(['Call', 'Pay', 'Collect', 'Return', 'Book', 'Renew'])} {n}", f"{c.pick(['Today', 'Tomorrow', 'Friday'])}, {c.time()}") for n in ["the plumber", "library books", "the van", "piano tuner", "ferry tickets", "passport", "the drill", "school lunch", "the sweep", "insurance"]]
    due, box, code, sender, amount = *c.some(range(1, 9), 2), c.int(100000, 999999), c.person(), c.money(12, 940)
    song = f"{c.pick(['Glass', 'Amber', 'Quiet'])} {c.pick(['Harbour', 'Signals', 'Orchard'])}"
    c.read("r1", f"When is “{tasks[due][0]}” due?", tasks[due][1].split(", ")[1], *layouts_a.twelve(tasks[due][1].split(", ")[1]))
    c.read("r2", "In the notifications, how much did the depot refund?", amount)
    c.read("r3", "Which song is the small player at the bottom right playing?", song)
    c.point("p1", "normal", "Point at the Add task button.")
    c.point("p2", "small", "Point at the pause icon in the small player at the bottom right.")
    c.point("p3", "dense", f"Point at the round checkbox of “{tasks[box][0]}”.")
    rows = "".join(f'<div class="row" style="gap:9px;height:37px;border-top:.5px solid var(--line)"><span{c.g("p3") + (c.q("p3") if i == box else "")} style="width:15px;height:15px;border-radius:50%;border:1.300px solid var(--text3)"></span><div><div class="t12">{n}</div><div class="t10 faint"{c.q("r1") if i == due else ""}>{d}</div></div></div>' for i, (n, d) in enumerate(tasks))
    front = Window("Reminders", "Errands", ["File", "Edit", "View", "Window", "Help"], bar("Errands", "", tool("share") + tool("more-horizontal")) + f'<div style="padding:10px 18px;flex:1"><div style="font-size:20px;font-weight:700;color:#e8712a;margin-bottom:7px">Errands</div>{rows}<div style="margin-top:12px"><span class="btn"{c.q("p1")}>{icon("plus", 12)} Add task</span></div></div>')
    def banner(y, name, title, text, mark=""): return f'<div class="row" style="position:absolute;right:12px;top:{y}px;width:330px;padding:10px 12px;gap:10px;border-radius:16px;background:var(--bar);backdrop-filter:blur(30px);box-shadow:0 8px 28px rgba(0,0,0,.35);z-index:40">{desktop.app_icon(c, name, 34)}<div><div class="t12" style="font-weight:600">{title}</div><div class="t11"{mark}>{text}</div></div></div>'
    player = f'<div class="row" style="position:absolute;right:14px;bottom:78px;width:250px;height:58px;padding:8px;gap:9px;border-radius:14px;background:var(--bar);backdrop-filter:blur(30px);box-shadow:0 8px 28px rgba(0,0,0,.4);z-index:40">{c.pic("path-autumn", "width:42px;height:42px")}<div style="flex:1"><div class="t11" style="font-weight:600"{c.q("r3")}>{song}</div><div class="t10 faint">{c.person()}</div></div>{marked(c, "p2", ["skip-back", "pause", "skip-forward"], "pause")}</div>'
    body = (desktop.frame(desktop.unmarked(back.html), (28, 52, 780, 540), False) + desktop.frame(desktop.unmarked(middle.html), (392, 196, 700, 470), False) + desktop.note(c, (60, 400, 330, 330)) + desktop.frame(front.html, (300, 158, 330, 550), True)
            + banner(38, "Messages", sender, sentence(c, 9)) + banner(110, "Mail", "Northside depot", f"We sent back €{amount} for the lamp.", c.q("r2")) + player)
    return front, body, {"Reminders", "Mail", "Numbers", "Notes", "Music", "Messages"}


ALL = {"map": map_, "video": video, "shop": shop, "dashboard": dashboard, "pdf": pdf, "slides": slides, "music": music, "form": form,
       "design": design, "tabs": tabs, "crowded": crowded}
