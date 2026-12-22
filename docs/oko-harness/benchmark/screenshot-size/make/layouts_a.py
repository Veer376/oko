"""Ten of the twenty layouts: reading, writing and talking. Each returns a Window and asks six questions."""

from html import escape

from desktop import LIGHTS, PLACES, Window, bar, icon, sentence, tool


def group(*tools): return f'<span class="group">{"".join(tools)}</span>'


def article(c, w, h):
    subjects = [("The river that would not stay put", "Valley Dispatch"), ("Why the night trains came back", "The Long Platform")]
    title, site = subjects[c.dark]
    writer, editor = c.people(2)
    minutes, photo_no, metres, year = c.int(6, 19), c.code(5), c.int(112, 987), c.int(1951, 1998)
    caption = f"Looking north from the {c.pick(PLACES)} crossing. Photo {photo_no}, {editor}"
    side = [(sentence(c, c.int(5, 8))[:-1], f"{c.int(2, 58)} min ago", c.int(12, 940)) for _ in range(7)]
    ask = c.int(1, 5)
    body = "".join(f"<p>{sentence(c, c.int(15, 24))} {sentence(c, c.int(10, 20))}</p>" for _ in range(3))
    rail = "".join(f'<div class="row" style="gap:10px;padding:8px 0;border-top:.5px solid var(--line)">{c.pic(style="width:74px;height:50px")}'
                   f'<div><div class="t12" style="font-weight:600;line-height:1.25">{t}</div><div class="t10 faint"{c.q("r3") if i == ask else ""}>'
                   f'{when} · {n} comments</div></div></div>' for i, (t, when, n) in enumerate(side))
    c.read("r1", "Who wrote this article?", writer)
    c.read("r2", "What's the photo number in the caption under the big picture?", photo_no)
    c.read("r3", f"How many comments does “{side[ask][0]}” have?", side[ask][2])
    c.point("p1", "normal", "Point at the Subscribe button.")
    c.point("p2", "small", "Point at the bookmark icon next to the author's name.")
    c.menu_target = "History" if not c.dark else "Bluetooth"
    c.point("p3", "dense", "Point at the History menu." if not c.dark else "Point at the Bluetooth icon in the menu bar.")
    tools = "".join(f'<span class="tool"{c.g("p2") + (c.q("p2") if n == "bookmark" else "")} style="width:20px;height:20px">{icon(n, 15)}</span>'
                    for n in ["heart", "bookmark", "link", "printer", "share"])
    html = (f'<div class="bar">{LIGHTS}{group(tool("chevron-left"), tool("chevron-right"))}{tool("sidebar")}<span class="gap"></span>'
            f'<span class="search" style="width:380px;justify-content:center;border-radius:13px">{icon("lock", 11)} {site.lower().replace(" ", "")}.example</span>'
            f'<span class="gap"></span>{group(tool("share"), tool("plus"), tool("copy"))}</div>'
            f'<div class="row" style="height:46px;padding:0 36px;border-bottom:1px solid var(--line);gap:22px;flex:none">'
            f'<b style="font:700 19px Georgia,serif">{site}</b><span class="t12 dim">World</span><span class="t12 dim">Rivers</span>'
            f'<span class="t12 dim">Science</span><span class="t12 dim">Letters</span><span class="gap"></span>'
            f'<span class="t12">Sign in</span><span class="btn go"{c.q("p1")}>Subscribe</span></div>'
            f'<div class="cols" style="padding:20px 36px;gap:34px"><div class="col" style="flex:1">'
            f'<h1 style="font:700 30px/1.12 Georgia,serif;margin-bottom:9px">{title}</h1>'
            f'<div class="row t12" style="gap:8px;margin-bottom:12px">{c.face(writer, 26)}<span{c.q("r1")}>{writer}</span>'
            f'<span class="faint">{c.int(2, 21)} December 2026 · {minutes} min read</span>{tools}</div>'
            f'{c.pic("coast" if not c.dark else "ridge-dusk", "width:100%;height:262px")}'
            f'<div class="t10 faint" style="margin:5px 0 12px"{c.q("r2")}>{caption}</div>'
            f'<div style="font:13px/1.55 Georgia,serif;display:flex;flex-direction:column;gap:10px">{body}'
            f'<p>In {year} the bank stood {metres} metres further east. {sentence(c, 20)}</p></div></div>'
            f'<div style="width:290px"><div class="t11 dim" style="font-weight:700;margin-bottom:8px">MOST READ TODAY</div>{rail}</div></div>')
    return Window("Safari", title, ["File", "Edit", "View", "History", "Bookmarks", "Window", "Help"], html)


def editor(c, w, h):
    names = ["queue", "ledger", "parcel", "signal", "tariff", "beacon"]
    word = names[c.int(0, 5)]
    retry, wait, commit = c.int(11, 97), c.int(1100, 9890), c.hexes(8)
    cap = word.capitalize()
    lines = [f"import Foundation", "import os", "", f"/// Sends each {word} once, and again when the line drops.", f"actor {cap}Sender {{",
             f"    static let retryLimit = {retry}", f"    static let timeoutMs = {wait}", f"    private let log = Logger(subsystem: \"{word}.core\", category: \"send\")",
             f"    private var waiting: [{cap}.ID: Task<Void, Never>] = [:]", "", f"    func send(_ {word}: {cap}) async throws -> Receipt {{",
             "        var attempt = 0", "        while attempt < Self.retryLimit {", "            do {",
             f"                let reply = try await line.post({word}, timeout: .milliseconds(Self.timeoutMs))",
             "                guard reply.status == 202 else { throw SendError.refused(reply.status) }",
             f"                log.info(\"sent \\({word}.id) after \\(attempt) tries\")", "                return Receipt(reply)",
             "            } catch let error as LineError where error.isTemporary {", "                attempt += 1",
             "                try await Task.sleep(for: .milliseconds(250 << min(attempt, 5)))", "            }", "        }",
             f"        throw SendError.gaveUp(after: attempt, build: \"{commit}\")", "    }", "",
             f"    func cancel(_ id: {cap}.ID) {{", "        waiting[id]?.cancel()", "        waiting[id] = nil", "    }", "}", "",
             f"extension {cap}Sender {{", f"    /// Used by the preview only.", f"    static var sample: {cap}Sender {{ .init(line: .quiet) }}", "}"]
    keywords = {"import", "actor", "static", "let", "private", "var", "func", "async", "throws", "while", "do", "try", "await", "guard", "else",
                "throw", "return", "catch", "as", "where", "extension"}
    def paint(line):
        if line.strip().startswith("///"): return f'<span style="color:#7f9f7a">{escape(line)}</span>'
        out = []
        for part in line.split(" "):
            safe = escape(part)
            out.append(f'<span style="color:{"#c0408f" if not c.dark else "#ff7ab2"}">{safe}</span>' if part.strip("(){") in keywords else safe)
        return " ".join(out)
    target, start = 18, c.int(1, 1)
    marks = {5: "r1", 6: "r2", 23: "r3"}
    code = "".join(f'<div class="row" style="height:17.500px;{"background:var(--sel);" if i == 13 else ""}"{c.g("p3")}{c.q("p3") if i == target else ""}>'
                   f'<span class="faint" style="width:38px;text-align:right;padding-right:12px">{i + start}</span>'
                   f'<span style="white-space:pre"{c.q(marks[i]) if i in marks else ""}>{paint(line)}</span></div>' for i, line in enumerate(lines))
    files = [f"{cap}Sender", f"{cap}", "Receipt", "LineError", "SendError", "Line", "QuietLine", "Backoff", "Clock+Test", "Router", "RouterTests", f"{cap}Tests"]
    tree = "".join(f'<div class="it{" on" if i == 0 else ""}" style="padding-left:26px;height:21px;font-size:11px">{icon("file-code", 13)}{f}.swift'
                   f'<span class="n">{c.pick(["M", "", "", "A"])}</span></div>' for i, f in enumerate(files))
    log = "".join(f'<div>{c.time()}:{c.int(10, 59)}.{c.int(100, 999)}  {c.pick(["info", "info", "debug", "error"])}  {word}.core  {c.words(6)} 0x{c.hexes(8)}</div>' for _ in range(8))
    c.read("r1", "What is retryLimit set to?", retry)
    c.read("r2", "What is timeoutMs set to?", f"{wait}", f"{wait:,}")
    c.read("r3", "What's the build string in the gaveUp error? Read it exactly.", commit)
    c.point("p1", "normal", "Point at the scheme menu that says iPhone 18.")
    c.point("p2", "small", "Point at the play button that runs the app.")
    c.point("p3", "dense", "Point at the line with the catch.")
    html = (f'<div class="bar">{LIGHTS}{tool("sidebar")}<span class="gap" style="flex:.35"></span><span class="tool"{c.q("p2")} style="width:20px;height:20px">{icon("play", 16)}</span>{tool("square")}'
            f'<b class="t12">{word}-core</b><span class="pill" style="background:var(--hover)">{icon("git-branch", 10)} {c.pick(["main", "retry-limits", "fix/late-reply"])}</span>'
            f'<span class="gap"></span><span class="btn"{c.q("p1")}>{icon("monitor", 13)} {word}App › iPhone 18</span>'
            f'<span class="t11 dim">Build Succeeded · {c.int(4, 58)}.{c.int(0, 9)} s</span><span class="gap"></span>{group(tool("plus"), tool("panel-right"))}</div>'
            f'<div class="cols"><div class="side" style="width:216px"><div class="row" style="gap:7px;padding:0 6px 6px;color:var(--text3)">'
            + "".join(icon(n, 13) for n in ["folder", "git-branch", "bookmark", "search", "triangle-alert", "bug", "list"]) +
            f'</div><div class="it" style="font-weight:600">{icon("folder", 14)}{word}-core</div>{tree}<h6>Packages</h6>'
            + "".join(f'<div class="it" style="height:21px;font-size:11px">{icon("package", 13)}{p}<span class="n">{c.int(1, 9)}.{c.int(0, 20)}.{c.int(0, 9)}</span></div>' for p in ["swift-line", "swift-collections", "ledger-kit"]) +
            f'</div><div class="col" style="flex:1"><div class="row t11" style="height:30px;border-bottom:.5px solid var(--line);flex:none">'
            f'<span style="padding:0 14px;background:var(--bg);font-weight:600">{cap}Sender.swift</span><span class="dim" style="padding:0 14px">Receipt.swift</span><span class="dim" style="padding:0 14px">{cap}Tests.swift</span></div>'
            f'<div class="mono" style="flex:1;font-size:12px;padding-top:5px;overflow:hidden;background:var(--bg)">{code}</div>'
            f'<div class="mono t10 dim" style="height:112px;border-top:.5px solid var(--line);padding:8px 14px;line-height:12.500px;background:var(--bg2)">{log}</div></div></div>')
    return Window("Xcode", f"{cap}Sender.swift", ["File", "Edit", "View", "Find", "Navigate", "Editor", "Product", "Debug", "Window", "Help"], html)


def spreadsheet(c, w, h):
    kinds = [["Rent", "Travel", "Software", "Catering", "Printing", "Repairs", "Courier", "Training", "Insurance", "Lighting"],
             ["Seed", "Fuel", "Fencing", "Feed", "Vet", "Wages", "Tools", "Water", "Transport", "Storage"]][c.dark]
    rows, used = [], set()
    for _ in range(26):
        number = c.int(1000, 9899)
        while number in used: number += 1
        used.add(number)
        rows.append([f"INV-{number}", c.person(), c.pick(kinds), f"{c.int(1, 28)} {c.pick(['Oct', 'Nov', 'Dec'])}", c.money(120, 9800), f"{c.int(2, 24)}%", c.money(8, 990), c.pick(["Paid", "Open", "Draft", "Sent"])])
    amount, vat, pointed = c.some(range(2, 24), 3)
    head = ["Invoice", "Customer", "Type", "Due", "Amount", "VAT", "Tax", "Status"]
    widths = [92, 178, 104, 74, 104, 58, 88, 74]
    def cell(r, k, value):
        mark = c.q("r1") if (r, k) == (amount, 4) else c.q("r2") if (r, k) == (vat, 6) else ""
        if k == 4: mark += c.g("p3") + (c.q("p3") if r == pointed else "")
        return f'<td{mark} style="text-align:{"right" if k in (4, 5, 6) else "left"}">{value}</td>'
    body = "".join(f'<tr style="{"background:var(--bg2)" if r % 2 else ""}"><td class="hd">{r + 2}</td>' + "".join(cell(r, k, v) for k, v in enumerate(row)) + "</tr>" for r, row in enumerate(rows))
    total = c.money(41000, 98000)
    c.read("r1", f"What's the amount on {rows[amount][0]}?", rows[amount][4])
    c.read("r2", f"How much tax is on {rows[vat][0]}?", rows[vat][6])
    c.read("r3", "What sum does the bar at the bottom of the window show?", total)
    c.point("p1", "normal", "Point at the Suppliers sheet tab.")
    c.point("p2", "small", "Point at the filter icon in the toolbar.")
    c.point("p3", "dense", f"Point at the amount for {rows[pointed][0]}.")
    icons = "".join(f'<span class="tool"{c.g("p2") + (c.q("p2") if n == "filter" else "")}>{icon(n, 15)}</span>' for n in ["zoom-in", "plus", "sigma", "table", "bar-chart-3", "type", "square", "image", "message-square", "filter", "sort" if False else "arrow-up-down"])
    tabs = "".join(f'<span class="btn"{c.q("p1") if t == "Suppliers" else ""} style="height:25px{";background:var(--sel)" if t == "Invoices" else ""}">{t}</span>' for t in ["Summary", "Invoices", "Suppliers", "Rates", "Archive"])
    style = "<style>.grid td,.grid th{height:20.500px;padding:0 8px;border:.5px solid var(--line);font-size:11px;white-space:nowrap;font-variant-numeric:tabular-nums}.grid th{background:var(--bg2);font-weight:600}.grid .hd{background:var(--bg2);color:var(--text3);font-size:10px;text-align:center;width:32px}</style>"
    html = (style + bar(["Northside accounts", "Farm ledger 2026"][c.dark], "", group(icons) + tool("share"))
            + f'<div class="row" style="height:38px;gap:7px;padding:0 14px;border-bottom:.5px solid var(--line);flex:none">{tabs}<span class="gap"></span><span class="t10 faint">Edited {c.int(2, 50)} min ago</span></div>'
            f'<div class="cols"><div style="flex:1;overflow:hidden"><table class="grid"><tr><th></th>' + "".join(f"<th style='width:{x}px'>{chr(65 + i)}</th>" for i, x in enumerate(widths)) + '</tr><tr><td class="hd">1</td>'
            + "".join(f"<th style='text-align:left'>{x}</th>" for x in head) + f'</tr>{body}</table></div>'
            f'<div style="width:216px;border-left:.5px solid var(--line);padding:14px;background:var(--bg2)"><b class="t12">Table</b>'
            + "".join(f'<div class="row t11" style="justify-content:space-between;height:27px"><span class="dim">{a}</span><span>{b}</span></div>' for a, b in [("Rows", "27"), ("Columns", "8"), ("Header rows", "1"), ("Footer rows", "0"), ("Font size", "11 pt"), ("Row height", "20 pt"), ("Grid lines", "On")])
            + f'<div style="height:.5px;background:var(--line);margin:10px 0"></div><b class="t12">Chart</b><div class="row" style="align-items:flex-end;gap:6px;height:130px;margin-top:10px">'
            + "".join(f'<span style="flex:1;height:{c.int(20, 100)}%;background:hsl({205 + i * 9} 70% 55%);border-radius:3px 3px 0 0"></span>' for i in range(8)) + "</div></div></div>"
            f'<div class="row t11" style="height:27px;gap:18px;padding:0 14px;border-top:.5px solid var(--line);background:var(--bar);flex:none"><span class="dim">Column E</span><span{c.q("r3")}>SUM {total}</span><span class="dim">AVERAGE {c.money(900, 4000)}</span><span class="dim">MIN {c.money(120, 200)}</span><span class="dim">MAX {c.money(9000, 9800)}</span></div>')
    return Window("Numbers", "accounts", ["File", "Edit", "Insert", "Table", "Organise", "Format", "Arrange", "View", "Window", "Help"], html)


def mail(c, w, h):
    subjects = c.some(["Revised quote for the hall", "Keys for the back gate", "Photos from Saturday", "Your ticket is confirmed", "Minutes and next steps", "Late delivery, sorry",
                       "New price list from January", "Can we move Thursday?", "Boiler service reminder", "Draft two of the leaflet", "Parking permit renewal", "Lost jacket, blue",
                       "Timetable for the workshop", "Your parcel is on its way", "Lunch on the 14th", "Contract to sign"], 12)
    people = c.people(12)
    opened, asked, pointed = 2, c.int(5, 7), c.int(8, 10)
    times = [c.time() if i < 6 else f"{c.int(1, 20)} Dec" for i in range(12)]
    while times.count(times[asked]) > 1: times[asked] = c.time()
    ref, phone = f"{c.code(3)}-{c.int(10000, 99999)}", f"0{c.int(20, 98)} {c.int(100, 999)} {c.int(1000, 9999)}"
    rows = "".join(f'<div{c.g("p3")}{c.q("p3") if i == pointed else ""} style="padding:7px 12px 7px 20px;border-radius:9px;border-bottom:.5px solid var(--line);height:57px;position:relative;{"background:var(--sel)" if i == opened else ""}">'
                   + ('<span style="position:absolute;left:7px;top:13px;width:7px;height:7px;border-radius:50%;background:var(--accent)"></span>' if i in (0, 1, 5) else "")
                   + f'<div class="row"><b class="t12">{people[i]}</b><span class="gap"></span><span class="t10 faint num"{c.q("r1") if i == asked else ""}>{times[i]}</span></div>'
                   f'<div class="t11">{s}</div><div class="t11 faint" style="white-space:nowrap;overflow:hidden">{sentence(c, 12)}</div></div>' for i, s in enumerate(subjects))
    boxes = [("inbox", "Inbox", c.int(3, 98)), ("star", "VIP", ""), ("flag", "Flagged", c.int(2, 19)), ("file", "Drafts", c.int(1, 9)), ("send", "Sent", ""), ("archive", "Archive", ""), ("trash", "Bin", "")]
    labels = ["Suppliers", "Building", "Travel", "Receipts", "Choir", "School"]
    counts = [c.int(2, 480) for _ in labels]
    pick = c.int(0, 5)
    c.read("r1", f"What time did the email “{subjects[asked]}” arrive?", times[asked], *( [times[asked].lstrip("0")] if ":" in times[asked] else []), *twelve(times[asked]))
    c.read("r2", "What's the reference number in the open email?", ref)
    c.read("r3", f"How many emails are in the {labels[pick]} mailbox?", counts[pick])
    c.point("p1", "normal", f"Point at the {labels[(pick + 2) % 6]} mailbox in the sidebar.")
    c.point("p2", "small", "Point at the forward button in the toolbar.")
    c.point("p3", "dense", f"Point at the email from {people[pointed]}.")
    acts = "".join(f'<span class="tool"{c.g("p2") + (c.q("p2") if n == "forward" else "")}>{icon(n, 16)}</span>' for n in ["archive", "trash-2", "reply", "reply-all", "forward", "flag", "folder"])
    html = (f'<div class="cols"><div class="side" style="width:196px"><div class="row" style="padding:5px 6px 10px">{LIGHTS}</div><h6>Favourites</h6>'
            + "".join(f'<div class="it{" on" if n == "Inbox" else ""}">{icon(i, 14)}{n}<span class="n">{k}</span></div>' for i, n, k in boxes)
            + "<h6>Folders</h6>" + "".join(f'<div class="it"{c.g("p1") + (c.q("p1") if i == (pick + 2) % 6 else "")}>{icon("folder", 14)}{n}<span class="n"{c.q("r3") if i == pick else ""}>{counts[i]}</span></div>' for i, n in enumerate(labels))
            + f'</div><div class="col" style="width:318px;border-right:.5px solid var(--line);padding:0 6px"><div class="row" style="height:48px;padding:0 10px;flex:none"><div><b>Inbox</b><div class="t10 faint">{c.int(400, 9000):,} messages, {boxes[0][2]} unread</div></div><span class="gap"></span>{tool("filter")}</div>{rows}</div>'
            f'<div class="col" style="flex:1"><div class="row" style="height:48px;padding:0 14px;gap:8px;flex:none">{group(acts)}<span class="gap"></span><span class="search" style="width:150px;border-radius:12px">{icon("search", 12)} Search</span></div>'
            f'<div style="padding:12px 26px"><div class="row" style="gap:10px">{c.face(people[opened], 36)}<div><b class="t13">{people[opened]}</b><div class="t11">{subjects[opened]}</div><div class="t10 faint">To: Building group; Cc: {c.person()}</div></div><span class="gap"></span><span class="t10 faint">{times[opened]}</span></div>'
            f'<div style="height:.5px;background:var(--line);margin:12px 0"></div><div class="t13" style="display:flex;flex-direction:column;gap:11px"><p>Hello all,</p><p>{sentence(c, 26)} {sentence(c, 14)}</p>'
            f'<p>Please quote <span{c.q("r2")}>{ref}</span> when you call us on {phone}. {sentence(c, 16)}</p>{c.pic(style="width:100%;height:178px")}<p>{sentence(c, 24)}</p><p>{sentence(c, 18)}</p><p>Best wishes,<br>{people[opened]}</p></div></div></div></div>')
    return Window("Mail", "Inbox", ["File", "Edit", "View", "Mailbox", "Message", "Format", "Window", "Help"], html)


def twelve(value):
    """13:57 may be read out as 1:57 pm; both are right."""
    if ":" not in value: return []
    hour, minute = int(value[:2]), value[3:]
    return [f"{(hour - 1) % 12 + 1}:{minute}"]


def chat(c, w, h):
    channels = c.some(["general", "design", "front-desk", "deliveries", "rota", "kitchen", "releases", "support", "field-notes", "random", "hiring", "facilities", "press", "pricing", "incidents"], 13)
    team = c.people(8)
    tracking, room, reacts = f"{c.code(4)}-{c.int(1000, 9999)}", f"{c.int(1, 9)}.{c.int(10, 48)}", c.some(range(2, 40), 9)
    times = sorted({c.time(8, 18) for _ in range(12)})[:9]
    says = [sentence(c, c.int(10, 26)) for _ in range(9)]
    says[2] = f"Van is loaded. Tracking is <b{c.q('r1')}>{tracking}</b>, ask for {team[3].split()[0]} at the gate."
    says[6] = f"Moved us to room <span{c.q('r2')}>{room}</span>, the projector in the old one is broken again."
    pointed, unread = c.int(6, 11), c.int(2, 4)
    rows = "".join(f'<div class="row" style="align-items:flex-start;gap:10px;padding:6px 18px">{c.face(team[i % 6], 32)}<div style="flex:1"><div class="row" style="gap:7px"><b class="t12">{team[i % 6]}</b><span class="t10 faint num"{c.q("r3") if i == 4 else ""}>{times[i]}</span></div>'
                   f'<div class="t13">{s}</div>' + (c.pic(style="width:250px;height:112px;margin-top:6px") if i == 4 else "")
                   + (f'<div class="row" style="gap:5px;margin-top:4px"><span class="pill" style="background:var(--sel)">👍 {reacts[i]}</span><span class="pill" style="background:var(--hover)">🎉 {c.int(1, 9)}</span></div>' if i % 3 == 0 else "") + "</div></div>" for i, s in enumerate(says[:8]))
    c.read("r1", "What's the tracking code in the chat?", tracking)
    c.read("r2", "Which room did we move to?", room)
    c.read("r3", f"What time was the message with the photo sent?", times[4], times[4].lstrip("0"), *twelve(times[4]))
    c.point("p1", "normal", f"Point at the Join call button.")
    c.point("p2", "small", "Point at the paperclip in the message box.")
    c.point("p3", "dense", f"Point at the {channels[pointed]} channel.")
    foot = "".join(f'<span class="tool"{c.g("p2") + (c.q("p2") if n == "paperclip" else "")} style="width:20px;height:20px">{icon(n, 15)}</span>' for n in ["plus", "bold", "italic", "link", "list", "code", "paperclip", "at-sign", "smile", "mic"])
    html = (f'<div class="cols"><div class="col" style="width:58px;background:{"#3a1d45" if not c.dark else "#17121c"};align-items:center;gap:12px;padding-top:46px;color:#fff">'
            + "".join(f'<span style="width:34px;height:34px;border-radius:9px;display:grid;place-items:center;background:rgba(255,255,255,{.24 if i == 0 else .08})">{icon(n, 17)}</span>' for i, n in enumerate(["home", "message-circle", "bell", "bookmark", "more-horizontal"]))
            + f'</div><div class="side" style="width:206px;margin-left:0;border-radius:0;margin:0"><div class="row" style="height:32px;padding:0 8px"><b>{["Harbour Works", "Night Kitchen"][c.dark]}</b><span class="gap"></span>{icon("pencil", 14)}</div><h6>Channels</h6>'
            + "".join(f'<div class="it{" on" if i == 1 else ""}"{c.g("p3") + (c.q("p3") if i == pointed else "")} style="height:23px">{icon("hash", 13)}<span style="{"font-weight:700" if i < unread else ""}">{n}</span>{f"<span class=n>{c.int(1, 60)}</span>" if i < unread else ""}</div>' for i, n in enumerate(channels))
            + "<h6>Direct messages</h6>" + "".join(f'<div class="it" style="height:25px">{c.face(p, 17)}{p}</div>' for p in team[:7])
            + f'</div><div class="col" style="flex:1"><div class="row" style="height:50px;padding:0 16px;gap:9px;border-bottom:.5px solid var(--line);flex:none"><b>#{channels[1]}</b><span class="t11 faint">{c.int(11, 90)} people · {sentence(c, 6)}</span><span class="gap"></span>'
            f'<span class="btn"{c.q("p1")}>{icon("headphones", 13)} Join call</span>{tool("search")}{tool("info")}</div><div style="flex:1;overflow:hidden;padding-top:6px">{rows}</div>'
            f'<div style="margin:8px 16px 14px;border:1px solid var(--line);border-radius:10px;padding:8px 10px"><div class="t13 faint" style="margin-bottom:7px">Message #{channels[1]}</div><div class="row" style="gap:3px">{foot}<span class="gap"></span>{icon("send", 16)}</div></div></div></div>')
    html = f'<div style="position:absolute;left:14px;top:16px;z-index:2">{LIGHTS}</div>' + html
    return Window("Messages", "Harbour Works", ["File", "Edit", "View", "Conversation", "Window", "Help"], html)


def calendar(c, w, h):
    days, first = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], 21
    names = c.some(["Dentist", "Budget call", "School run", "Piano tuner", "Site visit", "Lunch with Ines", "Stocktake", "Yoga", "Interview", "Van MOT", "Book club", "Choir", "Plumber", "Team review", "Design crit",
                    "Swim", "Parents' evening", "Payroll", "Tasting", "Eye test", "Train to Hull", "Physio"], 20)
    events, slot = [], 0
    for day in range(7):
        hour = 8 + c.int(0, 1) * .5
        while hour < 17 and slot < 20:
            length = c.pick([.75, 1, 1, 1.5])
            events.append((day, hour, length, names[slot], f"Room {c.int(1, 6)}.{c.int(10, 49)}" if c.int(0, 1) else c.pick(PLACES)))
            slot += 1
            hour += length + c.pick([.5, 1, 1.5, 2.5])
            if slot % 3 == 0: break
    pixel, column = 50, (w - 58 - 232) / 7
    def clock(x): return f"{int(x):02d}:{int(x % 1 * 60):02d}"
    asked = next(i for i, e in enumerate(events) if e[4].startswith("Room") and e[2] >= 1)
    begin = next(i for i, e in enumerate(events) if i != asked and i > 3 and e[2] >= 1)
    pointed = next(i for i, e in enumerate(events) if i not in (asked, begin) and i > 6)
    boxes = "".join(f'<div{c.g("p3") + (c.q("p3") if i == pointed else "")} style="position:absolute;left:{58 + d * column + 2:.1f}px;width:{column - 5:.1f}px;top:{(t - 8) * pixel + 4:.0f}px;height:{n * pixel - 3:.0f}px;border-radius:6px;padding:3px 7px;overflow:hidden;'
                    f'background:hsl({(i * 67) % 360} 70% {86 if not c.dark else 26}%);border-left:3px solid hsl({(i * 67) % 360} 65% 50%)"><div class="t11" style="font-weight:600;line-height:1.2">{name}</div>'
                    f'<div class="t9"{c.q("r1") if i == asked else c.q("r2") if i == begin else ""} style="opacity:.8">{clock(t)} · {where}</div></div>' for i, (d, t, n, name, where) in enumerate(events))
    lines = "".join(f'<div style="position:absolute;left:0;right:0;top:{i * pixel + 4}px;border-top:.5px solid var(--line)"><span class="t10 faint" style="position:absolute;top:-7px;left:14px;background:var(--bg);padding-right:5px">{8 + i:02d}:00</span></div>' for i in range(12))
    heads = "".join(f'<div style="width:{column}px;text-align:center"><span class="t11 dim">{d}</span> <b style="{"background:var(--accent);color:#fff;border-radius:11px;padding:2px 6px" if i == 1 else ""}">{first + i}</b></div>' for i, d in enumerate(days))
    mini = "".join(f'<span class="t10{" faint" if n < 1 else ""}" style="width:24px;height:20px;text-align:center;{"color:var(--accent);font-weight:700" if n == first + 1 else ""}">{n if 0 < n < 32 else (30 + n if n < 1 else n - 31)}</span>' for n in range(0, 35))
    birthday = c.person()
    c.read("r1", f"Which room is the {events[asked][3]} in?", events[asked][4].split()[1])
    start = clock(events[begin][1])
    c.read("r2", f"What time does {events[begin][3]} start?", start, start.lstrip("0"), *twelve(start), *([f"{(int(events[begin][1]) - 1) % 12 + 1}am", f"{(int(events[begin][1]) - 1) % 12 + 1}pm", f"{(int(events[begin][1]) - 1) % 12 + 1} o"] if start.endswith("00") else []))
    c.read("r3", "Whose birthday is listed under Coming up?", birthday)
    c.point("p1", "normal", "Point at the Today button.")
    c.point("p2", "small", "Point at the arrow that goes to the next week.")
    c.point("p3", "dense", f"Point at {events[pointed][3]} in the calendar.")
    html = (bar(f"December 2026", "", f'{group("".join(f"<span class=btn style=border:0;height:22px{chr(59) + chr(98) + "ackground:var(--sel)" if n == "Week" else ""}>{n}</span>" for n in ["Day", "Week", "Month", "Year"]))}<span class="gap"></span><span class="tool"{c.g("p2")}>{icon("chevron-left", 16)}</span><span class="btn"{c.q("p1")}>Today</span><span class="tool"{c.q("p2") + c.g("p2")}>{icon("chevron-right", 16)}</span>{tool("search")}')
            + f'<div class="cols"><div class="side" style="width:216px"><h6>December</h6><div style="display:flex;flex-wrap:wrap;padding:0 14px">{mini}</div><h6>Calendars</h6>'
            + "".join(f'<div class="it"><span style="width:11px;height:11px;border-radius:3px;background:hsl({i * 67} 65% 52%)"></span>{n}</div>' for i, n in enumerate(["Home", "Work", "School", "Birthdays", "Holidays", "Allotment"]))
            + f'<h6>Coming up</h6><div class="t11" style="padding:2px 8px"><div{c.q("r3")}>{birthday}’s birthday</div><div class="t10 faint">{first + 9} December</div></div><div class="t11" style="padding:6px 8px"><div>Bins: green and brown</div><div class="t10 faint">{first + 10} December</div></div></div>'
            f'<div class="col" style="flex:1"><div class="row" style="height:34px;padding-left:58px;border-bottom:.5px solid var(--line);flex:none">{heads}</div><div style="position:relative;flex:1;overflow:hidden">{lines}{boxes}</div></div></div>')
    return Window("Calendar", "December 2026", ["File", "Edit", "View", "Window", "Help"], html)


def settings(c, w, h):
    items = [("wifi", "Wi-Fi", 212), ("bluetooth", "Bluetooth", 212), ("globe", "Network", 212), ("bell", "Notifications", 2), ("volume-2", "Sound", 340), ("moon", "Focus", 262), ("timer", "Screen Time", 262),
             ("settings", "General", 220), ("palette", "Appearance", 230), ("accessibility", "Accessibility", 212), ("monitor", "Displays", 205), ("image", "Wallpaper", 190), ("battery-full", "Battery", 135), ("lock", "Privacy & Security", 212), ("users", "Users & Groups", 212), ("keyboard", "Keyboard", 220), ("printer", "Printers", 220)]
    chosen = ["Wi-Fi", "Battery"][c.dark]
    pointed = c.pick([n for _, n, _ in items if n != chosen])
    nets = c.some(["Harbour-Guest", "Mill Street 4", "NETGEAR-5G", "Quarry_Flat2", "Lamp Shop", "BT-Hub-88", "Canal Cafe", "Studio B", "Upstairs", "Printer-Direct"], 7)
    address, router, cycles, health = f"192.168.{c.int(2, 90)}.{c.int(11, 240)}", ":".join(c.hexes(2) for _ in range(6)), c.int(48, 912), c.int(81, 99)
    speed = c.int(240, 1180)
    if not c.dark:
        rows = [(f"{nets[0]}", f"Connected · Channel {c.int(36, 149)} · {speed} Mbps", "r1"), ("IP address", address, "r2"), ("Router", router, "r3")]
        c.read("r1", "How fast is the Wi-Fi connection, in Mbps?", speed)
        c.read("r2", "What's my IP address here?", address)
        c.read("r3", "What's the router's address, exactly?", router)
        listing = "".join(f'<div class="row" style="height:37px;padding:0 14px;border-top:.5px solid var(--line);gap:9px">{icon("wifi", 14)}<span class="t12">{n}</span><span class="gap"></span>{icon("lock", 11)}<span class="t10 faint">{c.pick(["WPA3", "WPA2", "Open"])}</span><span class="tool">{icon("more-horizontal", 15)}</span></div>' for n in nets[1:])
        heading, extra = "Other Networks", "Ask to join hotspots"
    else:
        serial, last = f"F{c.code(9)}", c.time()
        rows = [("Battery health", f"Normal · {health}% of the original capacity", "r1"), ("Cycle count", f"{cycles}", "r2"), ("Battery serial", serial, "r3")]
        c.read("r1", "What percentage of its original capacity does the battery have?", health)
        c.read("r2", "How many cycles has the battery had?", cycles)
        c.read("r3", "What's the battery serial, exactly?", serial)
        listing = "".join(f'<div class="row" style="height:37px;padding:0 14px;border-top:.5px solid var(--line);gap:9px">{icon("zap", 14)}<span class="t12">{n}</span><span class="gap"></span><span class="t10 faint">{c.int(1, 38)}% since {last}</span></div>' for n in ["Xcode", "Safari", "Mail", "Music", "Terminal", "Photos"])
        heading, extra = "Energy use by app", "Low Power Mode"
    c.point("p1", "normal", f"Point at {pointed} in the sidebar.")
    c.point("p2", "small", "Point at the question mark button at the bottom.")
    c.menu_target = "Window" if not c.dark else "Focus moon"
    c.point("p3", "dense", "Point at the Window menu." if not c.dark else "Point at the moon icon in the menu bar.")
    side = "".join(f'<div class="it{" on" if n == chosen else ""}"{c.g("p1") + (c.q("p1") if n == pointed else "")} style="height:29px"><span style="width:20px;height:20px;border-radius:5px;display:grid;place-items:center;background:hsl({hue} 70% 52%);color:#fff">{icon(i, 13, 2).replace("class=", "data-x=")}</span>{n}</div>' for i, n, hue in items)
    card = "background:var(--bg2);border-radius:12px;border:.5px solid var(--line);overflow:hidden"
    who = c.person()
    graph = "".join(f'<span style="flex:1;height:{c.int(15, 100)}%;background:var(--accent);opacity:.8;border-radius:2px 2px 0 0"></span>' for _ in range(48))
    html = (f'<div class="cols"><div class="side" style="width:226px"><div class="row" style="padding:5px 6px 8px">{LIGHTS}</div><div class="search" style="border-radius:12px;margin:0 4px 8px">{icon("search", 12)} Search</div>'
            f'<div class="row" style="gap:9px;padding:4px 8px 10px">{c.face(who, 36)}<div><b class="t12">{who}</b><div class="t10 faint">Account, iCloud and more</div></div></div>{side}</div>'
            f'<div class="col" style="flex:1;padding:0 34px"><div class="row" style="height:52px;gap:8px;flex:none">{group(tool("chevron-left"), tool("chevron-right"))}<b style="font-size:15px">{chosen}</b></div>'
            f'<div style="{card}"><div class="row" style="padding:13px 14px;gap:12px"><span style="width:40px;height:40px;border-radius:10px;background:var(--accent);color:#fff;display:grid;place-items:center">{icon("wifi" if not c.dark else "battery-full", 24)}</span><div style="flex:1"><b>{chosen}</b><div class="t11 dim">{sentence(c, 18)}</div></div><span style="width:38px;height:22px;border-radius:11px;background:#34c759;position:relative"><i style="position:absolute;right:2px;top:2px;width:18px;height:18px;border-radius:50%;background:#fff"></i></span></div>'
            + "".join(f'<div class="row" style="height:42px;padding:0 14px;border-top:.5px solid var(--line)"><span class="t12">{a}</span><span class="gap"></span><span class="t10 faint num"{c.q(k)}>{b}</span></div>' for a, b, k in rows)
            + f'</div><div class="row" style="align-items:flex-end;gap:2px;height:76px;margin:16px 4px 4px">{graph}</div><div class="t10 faint" style="margin:0 4px">Last 24 hours</div>'
            f'<b class="t12" style="margin:14px 4px 7px">{heading}</b><div style="{card};border-top:0">{listing}</div><div class="row" style="margin-top:13px;gap:10px"><span class="t12">{extra}</span><span class="gap"></span><span class="btn">Advanced…</span><span{c.q("p2")} style="width:21px;height:21px;border-radius:50%;border:.5px solid var(--line);background:var(--hover);display:grid;place-items:center;font-size:12px;font-weight:600">?</span></div></div></div>')
    return Window("System Settings", chosen, ["File", "Edit", "View", "Window", "Help"], html)


def finder(c, w, h):
    stems = c.some(["harbour-plan", "leaflet-final", "invoice-scan", "choir-photo", "site-survey", "keynote-draft", "van-insurance", "recipe-cards", "meeting-notes", "floor-plan", "logo-sketch", "budget-2027", "receipt", "timetable",
                    "press-kit", "interview", "garden-map", "contract", "backup-list", "poster-print", "route-north", "sound-check", "price-list", "voice-memo"], 22)
    kinds = [("pdf", "PDF document", "file-text"), ("jpg", "JPEG image", "image"), ("numbers", "Spreadsheet", "table"), ("mov", "Movie", "film"), ("txt", "Plain text", "file"), ("zip", "Archive", "archive")]
    files = [(f"{s}.{k[0]}", f"{c.int(1, 30)} {c.pick(['Oct', 'Nov', 'Dec'])} 2026, {c.time()}", f"{c.int(1, 940)}.{c.int(0, 9)} {c.pick(['KB', 'MB'])}", k) for s in stems for k in [c.pick(kinds)]]
    size, changed, pointed = c.some(range(1, 20), 3)
    free = f"{c.int(21, 390)}.{c.int(10, 99)}"
    rows = "".join(f'<div class="row t11" {c.g("p3") + (c.q("p3") if i == pointed else "")} style="height:23px;border-radius:6px;padding:0 10px;{"background:var(--bg2)" if i % 2 else ""}{";background:var(--accent);color:#fff" if i == 0 else ""}">'
                   f'<span style="width:300px" class="row">{icon(k[2], 14, style="margin-right:7px;opacity:.75")}{n}</span><span style="width:176px" class="num"{c.q("r2") if i == changed else ""}>{when}</span><span style="width:86px;text-align:right" class="num"{c.q("r1") if i == size else ""}>{big}</span><span style="padding-left:26px">{k[1]}</span></div>' for i, (n, when, big, k) in enumerate(files))
    c.read("r1", f"How big is {files[size][0]}?", files[size][2])
    c.read("r2", f"What time was {files[changed][0]} last changed?", files[changed][1].split(", ")[1], *twelve(files[changed][1].split(", ")[1]))
    c.read("r3", "How much space is left on the disk?", free)
    c.point("p1", "normal", "Point at Downloads in the sidebar.")
    c.point("p2", "small", "Point at the button that shows files as columns.")
    c.point("p3", "dense", f"Point at {files[pointed][0]}.")
    views = "".join(f'<span class="tool{" on" if n == "list" else ""}"{c.g("p2") + (c.q("p2") if n == "columns-2" else "")} style="width:22px;height:20px">{icon(n, 15)}</span>' for n in ["layout-grid", "list", "columns-2", "image"])
    places = [("clock", "Recents"), ("radio", "AirDrop"), ("layout-grid", "Applications"), ("monitor", "Desktop"), ("file-text", "Documents"), ("download", "Downloads"), ("film", "Movies"), ("music", "Music"), ("image", "Pictures")]
    html = (f'<div class="cols"><div class="side" style="width:190px"><div class="row" style="padding:5px 6px 10px">{LIGHTS}</div><h6>Favourites</h6>'
            + "".join(f'<div class="it{" on" if n == "Documents" else ""}"{c.g("p1") + (c.q("p1") if n == "Downloads" else "")} style="height:27px">{icon(i, 15)}{n}</div>' for i, n in places)
            + "<h6>Locations</h6>" + "".join(f'<div class="it" style="height:27px">{icon(i, 15)}{n}</div>' for i, n in [("cloud", "iCloud Drive"), ("hard-drive", "Macintosh HD"), ("hard-drive", "Backup 2 TB")])
            + "<h6>Tags</h6>" + "".join(f'<div class="it"><span style="width:10px;height:10px;border-radius:50%;background:{hue}"></span>{n}</div>' for n, hue in [("Urgent", "#ff5f57"), ("Waiting", "#febc2e"), ("Done", "#28c840"), ("Print", "#3d8bff")])
            + f'</div><div class="col" style="flex:1"><div class="row" style="height:50px;padding:0 14px;gap:9px;flex:none">{group(tool("chevron-left"), tool("chevron-right"))}<b>Documents</b><span class="gap"></span>{group(views)}{group(tool("arrow-up-down"), tool("share"), tool("tag"), tool("more-horizontal"))}<span class="search" style="width:140px;border-radius:12px">{icon("search", 12)} Search</span></div>'
            f'<div class="row t11 dim" style="height:25px;padding:0 20px;border-bottom:.5px solid var(--line);flex:none"><span style="width:300px">Name</span><span style="width:176px">Date Modified</span><span style="width:86px;text-align:right">Size</span><span style="padding-left:26px">Kind</span></div>'
            f'<div style="flex:1;padding:4px 10px;overflow:hidden">{rows}</div><div class="t10 dim" style="height:27px;border-top:.5px solid var(--line);display:grid;place-items:center;flex:none"><span{c.q("r3")}>{len(files)} items, {free} GB available</span></div></div></div>')
    return Window("Finder", "Documents", ["File", "Edit", "View", "Go", "Window", "Help"], html)


def terminal(c, w, h):
    port, digest, took = c.int(3100, 9890), c.hexes(12), f"{c.int(11, 94)}.{c.int(10, 99)}"
    user, host, out = "work", ["quarry", "beacon"][c.dark], []
    def prompt(command): return f'<span style="color:#7ee787">{user}@{host}</span> <span style="color:#79c0ff">~/projects/{["tariff", "signal"][c.dark]}</span> % {command}'
    out.append(prompt("ls -la build"))
    for _ in range(9):
        out.append(f"-rw-r--r--   1 {user}  staff  {c.int(1200, 99999):>7} {c.pick(['Oct', 'Nov', 'Dec'])} {c.int(1, 28):>2} {c.time()} {'-'.join(c.some(['core', 'line', 'send', 'route', 'cache', 'test', 'main', 'util', 'log'], 2))}.o")
    out.append(prompt("make test"))
    tests = c.some(["testEmptyQueue", "testLateReply", "testRetryLimit", "testCancelTwice", "testClockSkew", "testLongName", "testBadStatus", "testReopen", "testOrder", "testSplitFrame"], 10)
    slow = [c.int(11, 990) for _ in tests]
    asked, pointed = c.some(range(10), 2)
    names = []
    for i, t in enumerate(tests):
        bad = i == 6
        names.append(len(out))
        out.append(f'<span{c.q("r3") if i == asked else ""}><span style="color:{"#ff7b72" if bad else "#7ee787"}">{"✗ fail" if bad else "✓ pass"}</span>  {t:<18} {slow[i]:>4} ms</span>')
    out += [f"10 tests, 1 failed, finished in {took} s", prompt("docker push registry.example/line:edge"), f'<span{c.q("r2")}>edge: digest: sha256:{digest} size: {c.int(1400, 2800)}</span>', prompt("make serve"),
            "Watching 214 files for changes", f'<span{c.q("r1")}>Listening on http://localhost:{port}</span>', f"{c.time()}:07 GET /health 200 {c.int(1, 9)} ms", f"{c.time()}:09 GET /routes?area=north 200 {c.int(11, 88)} ms", f"{c.time()}:15 POST /send 202 {c.int(40, 190)} ms", f"{c.time()}:22 GET /health 200 3 ms", '<span style="background:#ccc">&nbsp;</span>']
    body = "".join(f'<div style="white-space:pre;height:15.500px;width:max-content;min-width:60%"{c.g("p3") + (c.q("p3") if i == names[pointed] else "")}>{line}</div>' for i, line in enumerate(out))
    c.read("r1", "Which port is the server listening on?", port)
    c.read("r2", "What's the sha256 digest of the pushed image? Read it exactly.", digest)
    c.read("r3", f"How many milliseconds did {tests[asked]} take?", slow[asked])
    c.point("p1", "normal", "Point at the logs tab.")
    c.point("p2", "small", "Point at the plus that opens a new tab.")
    c.point("p3", "dense", f"Point at the result of {tests[pointed]}.")
    tabs = "".join(f'<span class="t11"{c.q("p1") if n == "logs" else ""} style="height:26px;width:170px;display:grid;place-items:center;border-radius:13px;{"background:rgba(255,255,255,.16)" if i == 0 else "color:#9a9aa4"}">{n}</span>' for i, n in enumerate(["zsh — make serve", "logs", "ssh beacon", "htop"]))
    html = (f'<div class="bar" style="background:rgba(40,41,48,.8);color:#e6e6ea;border:0">{LIGHTS}<span class="gap"></span><span class="title">{user} — zsh — 128×44</span><span class="gap"></span></div>'
            f'<div class="row" style="height:34px;gap:6px;padding:0 10px;background:rgba(40,41,48,.8);color:#e6e6ea;flex:none">{tabs}<span class="gap"></span><span class="tool"{c.q("p2")} style="width:20px;height:20px;color:#e6e6ea">{icon("plus", 15)}</span></div>'
            f'<div class="mono" style="flex:1;background:rgba(20,21,26,.86);color:#d5d8de;font-size:11px;padding:8px 12px;overflow:hidden">{body}</div>')
    return Window("Terminal", "zsh", ["Shell", "Edit", "View", "Window", "Help"], html)


ALL = {"article": article, "editor": editor, "spreadsheet": spreadsheet, "mail": mail, "chat": chat, "calendar": calendar,
       "settings": settings, "finder": finder, "terminal": terminal}
