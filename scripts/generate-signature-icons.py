#!/usr/bin/env python3
"""Compile the reference page's 16-point icon paths to native SwiftUI paths."""
import argparse
import json
import math
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "Packages/Island/Sources/IslandUI/Signature/SignatureIconArtwork.swift"
MOTION_DEST = DEST.with_name("SignatureIconMotion.swift")
CSS_DEST = ROOT / "Design/icons/icon-motion.css"
SEARCH_WEB_DEST = ROOT / "Design/icons/search-glass.js"

def n(value):
    return f"{float(value):.6f}".rstrip("0").rstrip(".") or "0"

def point(x, y):
    return f"CGPoint(x: {n(x)}, y: {n(y)})"

def path_commands(source):
    tokens = re.findall(r"[A-Za-z]|[-+]?(?:\d*\.\d+|\d+)(?:[eE][-+]?\d+)?", source)
    out, x, y, start, command = [], 0, 0, (0, 0), None
    i = 0
    while i < len(tokens):
        if tokens[i].isalpha():
            command = tokens[i]; i += 1
        op = command.upper(); relative = command.islower()
        if op == "Z":
            out.append("p.closeSubpath()"); x, y = start; command = None; continue
        count = {"M": 2, "L": 2, "H": 1, "V": 1, "A": 7}[op]
        args = list(map(float, tokens[i:i+count])); i += count
        if op in ("M", "L"):
            x, y = args[0] + (x if relative else 0), args[1] + (y if relative else 0)
            out.append(f"p.{'move' if op == 'M' else 'addLine'}(to: {point(x,y)})")
            if op == "M": start = (x, y); command = "l" if relative else "L"
        elif op in ("H", "V"):
            if op == "H": x = args[0] + (x if relative else 0)
            else: y = args[0] + (y if relative else 0)
            out.append(f"p.addLine(to: {point(x,y)})")
        else:
            rx, ry, rotation, large, sweep, ex, ey = args
            assert rotation == 0, "The reference currently uses unrotated elliptical arcs"
            ex += x if relative else 0; ey += y if relative else 0
            dx, dy = (x-ex)/2, (y-ey)/2
            scale = max(1, math.sqrt(dx*dx/(rx*rx)+dy*dy/(ry*ry)))
            rx *= scale; ry *= scale
            factor = math.sqrt(max(0, (rx*rx*ry*ry-rx*rx*dy*dy-ry*ry*dx*dx)/(rx*rx*dy*dy+ry*ry*dx*dx)))
            if large == sweep: factor = -factor
            cx, cy = factor*rx*dy/ry+(x+ex)/2, -factor*ry*dx/rx+(y+ey)/2
            a = math.atan2((y-cy)/ry, (x-cx)/rx)
            b = math.atan2((ey-cy)/ry, (ex-cx)/rx)
            delta = (b-a) % (2*math.pi) if sweep else -((a-b) % (2*math.pi))
            steps = max(1, math.ceil(abs(delta)/(math.pi/2)))
            for step in range(steps):
                t0, t1 = a+delta*step/steps, a+delta*(step+1)/steps
                k = 4/3*math.tan((t1-t0)/4)
                p1 = point(cx+rx*(math.cos(t0)-k*math.sin(t0)), cy+ry*(math.sin(t0)+k*math.cos(t0)))
                p2 = point(cx+rx*(math.cos(t1)+k*math.sin(t1)), cy+ry*(math.sin(t1)-k*math.cos(t1)))
                end = point(cx+rx*math.cos(t1), cy+ry*math.sin(t1))
                out.append(f"p.addCurve(to: {end}, control1: {p1}, control2: {p2})")
            x, y = ex, ey
    return out

def generate():
    source = (ROOT / "Design/icons/icons.js").read_text()
    icons = re.findall(r"^  (\w+): '([^']+)'", source, re.M)
    lines = ["// Generated from Design/icons/icons.js. Run scripts/generate-signature-icons.py.", "import SwiftUI", "", "extension SignatureIcon {", "    static func artwork(_ name: Name) -> [Part] {", "        switch name {"]
    for name, svg in icons:
        lines += [f"        case .{name}:", "            return ["]
        for element in ET.fromstring("<svg>"+svg+"</svg>"):
            a = element.attrib; classes = a.get("class", "").split(); active = "a" in classes
            commands = []
            if element.tag == "path": commands = path_commands(a["d"])
            elif element.tag == "rect":
                rect = f"CGRect(x: {a['x']}, y: {a['y']}, width: {a['width']}, height: {a['height']})"
                radius = n(a.get("rx", "0"))
                commands = [f"p.addRoundedRect(in: {rect}, cornerSize: CGSize(width: {radius}, height: {radius}))"]
            elif element.tag == "circle":
                r = float(a["r"])
                commands = [f"p.addEllipse(in: CGRect(x: {n(float(a['cx'])-r)}, y: {n(float(a['cy'])-r)}, width: {n(2*r)}, height: {n(2*r)}))"]
            else: raise ValueError(element.tag)
            stroke = 1.9 if "s" in classes else 1.3 if "r" in classes else 1.5 if "l" in classes else 0 if active else 1.5
            anchor = a.get("data-anchor", "").split()
            anchor_arg = f", anchor: UnitPoint(x: {n(float(anchor[0])/16)}, y: {n(float(anchor[1])/16)})" if anchor else ""
            lines += ["                Part(path: Path { p in"] + ["                    "+line for line in commands]
            lines += [f"                }}, active: {str(active).lower()}, filled: {str(active and not {'s', 'l'}.intersection(classes)).lower()}, stroke: {stroke}, opacity: {n(a.get('opacity','1'))}{anchor_arg}),"]
        lines += ["            ]"]
    # Icons that only exist in Swift live in SignatureIconHandArtwork.swift, where this script never writes.
    lines += ["        default:", "            return handArtwork(name)", "        }", "    }", "}", ""]
    return "\n".join(lines)

def generate_motion(motion):
    icons = dict(re.findall(r"^  (\w+): '([^']+)'", (ROOT / "Design/icons/icons.js").read_text(), re.M))
    swift = ["// Generated from Design/icons/icon-motion.json. Run scripts/generate-signature-icons.py.",
             "import Foundation", "", "extension SignatureIcon {",
             "    static func motion(_ name: Name, part: Int) -> Motion? {", "        switch (name, part) {"]
    css = ["/* Generated from Design/icons/icons.js and icon-motion.json. */"]
    reduced = []
    defaults = dict(x=0, y=0, sx=1, sy=1, angle=0, opacity=1)
    def pose(values):
        return ".init(" + ", ".join(f"{k}: {n(values[k])}" for k in defaults if k in values) + ")"
    def style(values, opacity=1):
        v = defaults | values
        return f"translate: {n(v['x'])}px {n(v['y'])}px; rotate: {n(v['angle'])}deg; scale: {n(v['sx'])} {n(v['sy'])}; opacity: {n(v['opacity'] * opacity)};"
    for name, spec in motion.items():
        if name == "search": continue
        elements = list(ET.fromstring("<svg>"+icons[name]+"</svg>"))
        for index, part in spec["parts"].items():
            element = elements[int(index)]
            assert "a" in element.get("class", "").split(), (name, index)
            selector = f'.i[data-i="{name}"] > :nth-child({int(index)+1})'
            anchor = element.get("data-anchor", "").split()
            if anchor:
                css += [f"{selector} {{ transform-box: view-box; transform-origin: {anchor[0]}px {anchor[1]}px; }}"]
            hover = part.get("hover", {})
            frames = part.get("frames", [])
            if frames:
                assert frames[0]["t"] == 0 and frames[-1]["t"] == 1
                assert all(a["t"] < b["t"] for a, b in zip(frames, frames[1:]))
            swift += [f"        case (.{name}, {index}):", f"            return Motion(duration: {n(spec.get('duration', 1))}, hover: {pose(hover)}, frames: ["]
            swift += [f"                .init(time: {n(frame['t'])}, pose: {pose(frame)})," for frame in frames]
            swift += ["            ])"]
            base_opacity = float(element.get("opacity", 1))
            if hover:
                interaction = 'button:enabled:is(:hover, :focus-visible)' if name == 'copy' else 'button:hover'
                css += [f"{interaction} {selector} {{ {style(hover, base_opacity)} }}"]
                reduced += [f"  {interaction} {selector} {{ {style({}, base_opacity)} }}"]
            if frames:
                animation = f"signature-{name}-{index}"
                css += [f'.i.is-live[data-i="{name}"] > :nth-child({int(index)+1}) {{ animation: {animation} {n(spec["duration"])}s var(--out) infinite; }}', f"@keyframes {animation} {{"]
                css += [f"  {n(frame['t']*100)}% {{ {style(frame, base_opacity)} }}" for frame in frames]
                css += ["}"]
    swift += ["        default: return nil", "        }", "    }", "}", ""]
    search_swift, search_css, search_web = generate_search(motion["search"], icons["search"], pose)
    swift += search_swift
    css += search_css
    css += ["@media (prefers-reduced-motion: reduce) {"] + reduced + ["}"]
    return "\n".join(swift), "\n".join(css) + "\n", search_web

def generate_search(spec, artwork, pose):
    # The two timed tracks share the ordinary magnifier's centre; only the lens
    # interior needs a separate paint operation in each renderer.
    rim = ET.fromstring(f"<svg>{artwork}</svg>")[0]
    cx, cy = float(rim.attrib["cx"]), float(rim.attrib["cy"])
    glass = spec["reflection"]
    assert 0 < glass["apertureRadius"] <= float(rim.attrib["r"]) - 0.75
    look = spec["look"]
    assert look[0] == {"t": 0} and look[-1] == {"t": 1}
    assert all(a["t"] < b["t"] for a, b in zip(look, look[1:]))
    stops = glass["exposure"]
    assert stops[0] == [0, 0] and stops[-1] == [1, 0]
    travel = glass["travel"]
    def reflection(start, end):
        return [{"t": start+(end-start)*progress, "x": travel*(2*progress-1),
                 "y": -travel*(2*progress-1), "opacity": opacity} for progress, opacity in stops]
    def dark(t, x): return {"t": t, "x": x, "y": -x, "opacity": 0}
    live = [dark(0, -travel)] + [frame for span in glass["passes"] for frame in reflection(*span)] + [dark(1, travel)]
    hover = reflection(0, 1)
    duration, hover_duration = n(spec["duration"]), n(spec["hoverDuration"])
    def gradient(values):
        return "[" + ", ".join(f".init(at: {n(at)}, opacity: {n(value)})" for at, value in values) + "]"
    def frames(values):
        return [f"        .init(time: {n(frame['t'])}, pose: {pose(frame)})," for frame in values]
    x, y, width, height = map(n, glass["band"])
    start, end = map(n, glass["falloffRange"])
    xa, ya, xb, yb = map(n, spec["lookCurve"])
    swift = [
        "// Search uses a whole-glyph pose and a separately clipped reflection.",
        "enum SignatureSearchMotion {",
        "    struct Stop { let at: Double; let opacity: Double }",
        f"    static let duration: TimeInterval = {duration}",
        f"    static let hoverDuration: TimeInterval = {hover_duration}",
        f"    static let lensCentre = CGPoint(x: {n(cx)}, y: {n(cy)})",
        f"    static let apertureRadius: CGFloat = {n(glass['apertureRadius'])}",
        f"    static let beamAngle: Double = {n(glass['angle'])}",
        f"    static let beam = CGRect(x: {x}, y: {y}, width: {width}, height: {height})",
        f"    static let falloffRange: ClosedRange<CGFloat> = {start}...{end}",
        f"    static let profile: [Stop] = {gradient(glass['profile'])}",
        f"    static let falloff: [Stop] = {gradient(glass['falloff'])}",
        f"    static let lookCurve: (Double, Double, Double, Double) = ({xa}, {ya}, {xb}, {yb})",
        "    static let look: [SignatureIcon.Motion.Frame] = [", *frames(look), "    ]",
        "    static let liveReflection: [SignatureIcon.Motion.Frame] = [", *frames(live), "    ]",
        "    static let hoverReflection: [SignatureIcon.Motion.Frame] = [", *frames(hover), "    ]",
        "}", "",
    ]
    css = [
        f'.i[data-i="search"] .search-pose {{ transform-box: view-box; transform-origin: {n(cx)}px {n(cy)}px; }}',
        f'.i.is-live[data-i="search"] .search-pose {{ animation: signature-search-look {duration}s cubic-bezier({xa}, {ya}, {xb}, {yb}) infinite; }}',
        f'.i.is-live[data-i="search"] .search-light {{ animation: signature-search-light {duration}s linear infinite; }}',
        f':is(button:enabled:is(:hover, :focus-visible), [data-search-preview]:is(:hover, :focus-within)) .i[data-i="search"]:not(.is-live) .search-light {{ animation: signature-search-hover {hover_duration}s linear; }}',
    ]
    for name, values in [("look", look), ("light", live), ("hover", hover)]:
        css += [f"@keyframes signature-search-{name} {{"]
        for frame in values:
            x, y = n(frame.get("x", 0)), n(frame.get("y", 0))
            transform = f"translate({x}px, {y}px)"
            if name == "look": transform += f" rotate({n(frame.get('angle', 0))}deg)"
            alpha = "" if name == "look" else f" opacity: {n(frame['opacity'])};"
            css += [f"  {n(100*frame['t'])}% {{ transform: {transform};{alpha} }}"]
        css += ["}"]
    css += ['@media (prefers-reduced-motion: reduce) {',
            '  .i[data-i="search"] :is(.search-pose, .search-light) { animation: none !important; }', '}']
    data = dict(centre=[cx, cy], **{key: glass[key] for key in ("apertureRadius", "angle", "band", "profile", "falloffRange", "falloff")})
    web = ("// Generated from Design/icons/icon-motion.json. Run scripts/generate-signature-icons.py.\n"
           + "export const searchGlass = " + json.dumps(data, separators=(",", ":"), indent=None) + ";\n"
           + f"export const searchDuration = {duration};\n")
    return swift, css, web

if __name__ == "__main__":
    parser = argparse.ArgumentParser(); parser.add_argument("--check", action="store_true"); args = parser.parse_args()
    spec = json.loads((ROOT / "Design/icons/icon-motion.json").read_text())
    motion, css, search_web = generate_motion(spec)
    for destination, output in [(DEST, generate()), (MOTION_DEST, motion), (CSS_DEST, css), (SEARCH_WEB_DEST, search_web)]:
        if args.check:
            if not destination.exists() or destination.read_text() != output:
                raise SystemExit(f"{destination.name} is out of date")
        else: destination.write_text(output)
