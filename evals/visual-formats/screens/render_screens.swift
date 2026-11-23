import AppKit
import Foundation

struct WindowSpec: Decodable {
    let x: Double, y: Double, w: Double, h: Double
    let title: String
    let url: String?
}
struct SidebarItem: Decodable {
    let title: String, sub: String
    let active: Bool?
}
struct DialogSpec: Decodable {
    let title: String
    let body: [String]
    let button: String
}
struct VideoSpec: Decodable {
    let title: String, meta: String, boardTitle: String, formula: String
    let steps: [String]
}
struct NodeSpec: Decodable {
    let x: Double, y: Double, w: Double, h: Double
    let title: String, sub: String, fill: String, stroke: String
}
struct ScreenSpec: Decodable {
    let app: String
    let window: WindowSpec
    let sidebar: [SidebarItem]?
    let heading: String?
    let subheading: String?
    let lines: [String]?
    let dialog: DialogSpec?
    let video: VideoSpec?
    let nodes: [NodeSpec]?
    let edges: [[Double]]?
    let kicker: String?
    let intro: [String]?
    let callout: [String]?
    let listTitle: String?
}

func hex(_ s: String, alpha: CGFloat = 1) -> NSColor {
    let h = s.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    var v: UInt64 = 0
    Scanner(string: h).scanHexInt64(&v)
    return NSColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
}

func fillRR(_ cg: CGContext, _ r: CGRect, _ rad: CGFloat, _ c: NSColor) {
    cg.saveGState(); cg.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
    cg.setFillColor(c.cgColor); cg.fillPath(); cg.restoreGState()
}
func strokeRR(_ cg: CGContext, _ r: CGRect, _ rad: CGFloat, _ c: NSColor, _ w: CGFloat = 1) {
    cg.saveGState(); cg.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
    cg.setStrokeColor(c.cgColor); cg.setLineWidth(w); cg.strokePath(); cg.restoreGState()
}
func txt(_ s: String, _ x: CGFloat, _ y: CGFloat, _ sz: CGFloat, _ wt: NSFont.Weight = .regular,
         _ c: NSColor = NSColor(white: 0.12, alpha: 1), _ mw: CGFloat? = nil, _ al: NSTextAlignment = .left, _ mono: Bool = false) {
    let f = mono ? NSFont.monospacedSystemFont(ofSize: sz, weight: wt) : NSFont.systemFont(ofSize: sz, weight: wt)
    let p = NSMutableParagraphStyle(); p.alignment = al; p.lineSpacing = sz * 0.22
    let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c, .paragraphStyle: p]
    let ns = NSAttributedString(string: s, attributes: a)
    if let mw { ns.draw(with: CGRect(x: x, y: y, width: mw, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading]) }
    else { ns.draw(at: CGPoint(x: x, y: y)) }
}
func arr(_ cg: CGContext, _ a: CGPoint, _ b: CGPoint) {
    cg.saveGState(); cg.setStrokeColor(NSColor(white: 0.35, alpha: 1).cgColor); cg.setLineWidth(2)
    cg.move(to: a); cg.addLine(to: b); cg.strokePath()
    let ang = atan2(b.y - a.y, b.x - a.x), l: CGFloat = 9
    cg.move(to: CGPoint(x: b.x - l * cos(ang - .pi / 6), y: b.y - l * sin(ang - .pi / 6)))
    cg.addLine(to: b)
    cg.addLine(to: CGPoint(x: b.x - l * cos(ang + .pi / 6), y: b.y - l * sin(ang + .pi / 6)))
    cg.strokePath(); cg.restoreGState()
}

let dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let specs = try JSONDecoder().decode([String: ScreenSpec].self, from: Data(contentsOf: dir.appendingPathComponent("screens.json")))

for (name, spec) in specs.sorted(by: { $0.key < $1.key }) {
    let W: CGFloat = 1280, H: CGFloat = 800
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let rawCtx = NSGraphicsContext(bitmapImageRep: rep)!
    let cg = rawCtx.cgContext
    cg.translateBy(x: 0, y: H); cg.scaleBy(x: 1, y: -1)
    let ctx = NSGraphicsContext(cgContext: cg, flipped: true)
    NSGraphicsContext.current = ctx

    let cols = [hex("#d9e6f5").cgColor, hex("#ebe6f0").cgColor, hex("#dcebe8").cgColor] as CFArray
    cg.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols, locations: [0, 0.55, 1])!, start: .zero, end: CGPoint(x: W, y: H), options: [])
    cg.setFillColor(NSColor(white: 0.98, alpha: 0.88).cgColor); cg.fill(CGRect(x: 0, y: 0, width: W, height: 28))
    cg.setFillColor(NSColor(white: 0.82, alpha: 0.9).cgColor); cg.fill(CGRect(x: 0, y: 28, width: W, height: 1))
    txt("●", 18, 5, 13, .bold); txt(spec.app, 42, 6, 13, .semibold)
    txt("File    Edit    View    Window    Help", 118, 6, 13, .regular, NSColor(white: 0.25, alpha: 1))

    // Wi-Fi icon
    cg.saveGState(); cg.setStrokeColor(NSColor(white: 0.15, alpha: 1).cgColor); cg.setLineWidth(1.7); cg.setLineCap(.round)
    let wx: CGFloat = 1122, wy: CGFloat = 19
    for r in [CGFloat(4.5), 8.0, 11.5] {
        cg.addArc(center: CGPoint(x: wx, y: wy), radius: r, startAngle: -.pi * 0.78, endAngle: -.pi * 0.22, clockwise: false); cg.strokePath()
    }
    cg.setFillColor(NSColor(white: 0.15, alpha: 1).cgColor); cg.fillEllipse(in: CGRect(x: wx - 1.5, y: wy - 1.5, width: 3, height: 3)); cg.restoreGState()
    strokeRR(cg, CGRect(x: 1148, y: 8, width: 24, height: 12), 3, NSColor(white: 0.22, alpha: 1), 1.2)
    fillRR(cg, CGRect(x: 1150, y: 10, width: 18, height: 8), 1.5, NSColor(white: 0.22, alpha: 1))
    txt("Mon 10:42 AM", 1182, 6, 13, .medium, NSColor(white: 0.15, alpha: 1))

    let win = CGRect(x: spec.window.x, y: spec.window.y, width: spec.window.w, height: spec.window.h)
    cg.saveGState(); cg.setShadow(offset: CGSize(width: 0, height: 12), blur: 30, color: NSColor(white: 0, alpha: 0.16).cgColor)
    fillRR(cg, win, 12, .white); cg.restoreGState()
    fillRR(cg, CGRect(x: win.minX, y: win.minY, width: win.width, height: 40), 12, hex("#f5f5f7"))
    cg.setFillColor(hex("#f5f5f7").cgColor); cg.fill(CGRect(x: win.minX, y: win.minY + 24, width: win.width, height: 16))
    cg.setFillColor(hex("#e0e0e4").cgColor); cg.fill(CGRect(x: win.minX, y: win.minY + 40, width: win.width, height: 1))
    for (dx, c) in [(CGFloat(18), hex("#ff5f57")), (38, hex("#febc2e")), (58, hex("#28c840"))] {
        cg.setFillColor(c.cgColor); cg.fillEllipse(in: CGRect(x: win.minX + dx, y: win.minY + 14, width: 12, height: 12))
    }
    if let url = spec.window.url {
        let pill = CGRect(x: win.midX - 180, y: win.minY + 7, width: 360, height: 26)
        fillRR(cg, pill, 7, hex("#e8e8ed"))
        txt(url, pill.minX, pill.minY + 5, 12, .regular, hex("#48484a"), pill.width, .center)
    } else {
        txt(spec.window.title, win.minX, win.minY + 12, 13, .semibold, hex("#3a3a3c"), win.width, .center)
    }
    strokeRR(cg, win, 12, hex("#c8c8cc"), 1)

    if let sidebar = spec.sidebar {
        cg.setFillColor(hex("#f9f9fb").cgColor); cg.fill(CGRect(x: win.minX + 1, y: win.minY + 41, width: 185, height: win.height - 42))
        cg.setFillColor(hex("#e5e5ea").cgColor); cg.fill(CGRect(x: win.minX + 186, y: win.minY + 41, width: 1, height: win.height - 42))
        for (i, item) in sidebar.enumerated() {
            let sy = win.minY + 58 + CGFloat(i) * 66
            if item.active == true { fillRR(cg, CGRect(x: win.minX + 12, y: sy, width: 162, height: 52), 8, hex("#fce48e", alpha: 0.65)) }
            txt(item.title, win.minX + 22, sy + 8, 13, .semibold)
            txt(item.sub, win.minX + 22, sy + 28, 11, .regular, hex("#636366"))
        }
        let bx = win.minX + 220
        if let h = spec.heading { txt(h, bx, win.minY + 70, 22, .bold) }
        if let s = spec.subheading { txt(s, bx, win.minY + 102, 12, .regular, hex("#8e8e93")) }
        for (i, line) in (spec.lines ?? []).enumerated() { txt(line, bx, win.minY + 144 + CGFloat(i) * 34, 15, .regular, hex("#2c2c2e")) }
    }

    if let d = spec.dialog {
        for (i, line) in (spec.lines ?? []).enumerated() { txt(line, win.minX + 42, win.minY + 68 + CGFloat(i) * 22, i == 0 ? 14 : 12, i == 0 ? .medium : .regular, i == 0 ? hex("#1d1d1f") : hex("#8e8e93")) }
        let a = CGRect(x: 410, y: 245, width: 460, height: 220)
        cg.saveGState(); cg.setShadow(offset: CGSize(width: 0, height: 14), blur: 34, color: NSColor(white: 0, alpha: 0.24).cgColor)
        fillRR(cg, a, 14, hex("#fbfbfd")); cg.restoreGState()
        strokeRR(cg, a, 14, hex("#ccccd0"), 1.2)
        fillRR(cg, CGRect(x: a.minX + 36, y: a.minY + 34, width: 48, height: 48), 12, hex("#fad63c"))
        txt("!", a.minX + 36, a.minY + 40, 28, .bold, hex("#1d1d1f"), 48, .center)
        txt(d.title, a.minX + 104, a.minY + 34, 15, .bold, hex("#1d1d1f"), 330)
        for (i, line) in d.body.enumerated() { txt(line, a.minX + 104, a.minY + 78 + CGFloat(i) * 22, 13, .regular, hex("#48484a"), 330) }
        let btn = CGRect(x: a.maxX - 96, y: a.maxY - 48, width: 74, height: 30)
        fillRR(cg, btn, 7, hex("#147afa"))
        txt(d.button, btn.minX, btn.minY + 6, 13, .semibold, .white, btn.width, .center)
    }

    if let v = spec.video {
        let vr = CGRect(x: win.minX + 24, y: win.minY + 60, width: 772, height: 434)
        fillRR(cg, vr, 10, hex("#191e28"))
        let wb = CGRect(x: vr.minX + 240, y: vr.minY + 46, width: 470, height: 270)
        fillRR(cg, wb, 8, hex("#f5f5f7"))
        txt(v.boardTitle, wb.minX + 24, wb.minY + 24, 18, .bold)
        for (i, step) in v.steps.enumerated() {
            let sx = wb.minX + 24 + CGFloat(i) * 150
            fillRR(cg, CGRect(x: sx, y: wb.minY + 86, width: 112, height: 48), 8, hex(i == 2 ? "#e0f5e0" : "#d9ebff"))
            txt(step, sx, wb.minY + 101, 14, .semibold, hex("#1d1d1f"), 112, .center)
            if i < 2 { arr(cg, CGPoint(x: sx + 116, y: wb.minY + 110), CGPoint(x: sx + 146, y: wb.minY + 110)) }
        }
        txt(v.formula, wb.minX + 24, wb.minY + 178, 16, .medium, hex("#48484a"), nil, .left, true)
        cg.setFillColor(hex("#3f4c66").cgColor); cg.fillEllipse(in: CGRect(x: vr.minX + 92, y: vr.minY + 110, width: 68, height: 68))
        fillRR(cg, CGRect(x: vr.minX + 66, y: vr.minY + 186, width: 120, height: 175), 28, hex("#37435a"))
        cg.setFillColor(NSColor(white: 0, alpha: 0.55).cgColor); cg.fillEllipse(in: CGRect(x: vr.midX - 34, y: vr.midY - 34, width: 68, height: 68))
        cg.setFillColor(NSColor.white.cgColor); cg.move(to: CGPoint(x: vr.midX - 10, y: vr.midY - 16)); cg.addLine(to: CGPoint(x: vr.midX + 18, y: vr.midY)); cg.addLine(to: CGPoint(x: vr.midX - 10, y: vr.midY + 16)); cg.closePath(); cg.fillPath()
        fillRR(cg, CGRect(x: vr.minX + 20, y: vr.maxY - 30, width: vr.width - 40, height: 4), 2, NSColor(white: 1, alpha: 0.28))
        fillRR(cg, CGRect(x: vr.minX + 20, y: vr.maxY - 30, width: 185, height: 4), 2, hex("#f23d3d"))
        txt(v.title, win.minX + 24, vr.maxY + 18, 20, .bold)
        txt(v.meta, win.minX + 24, vr.maxY + 50, 13, .regular, hex("#6e6e73"))
    }

    if let nodes = spec.nodes {
        if let h = spec.heading { txt(h, win.minX + 44, win.minY + 68, 22, .bold) }
        if let s = spec.subheading { txt(s, win.minX + 44, win.minY + 98, 14, .regular, hex("#6e6e73")) }
        for n in nodes {
            let nr = CGRect(x: n.x, y: n.y, width: n.w, height: n.h)
            fillRR(cg, nr, 14, hex(n.fill)); strokeRR(cg, nr, 14, hex(n.stroke), 1.5)
            txt(n.title, nr.minX, nr.minY + 22, 16, .semibold, hex("#1d1d1f"), nr.width, .center)
            txt(n.sub, nr.minX, nr.minY + 48, 12, .regular, hex("#555555"), nr.width, .center)
        }
        for e in spec.edges ?? [] where e.count == 4 { arr(cg, CGPoint(x: e[0], y: e[1]), CGPoint(x: e[2], y: e[3])) }
    }

    if let kicker = spec.kicker {
        let x = win.minX + 56, mw: CGFloat = 640
        txt(kicker, x, win.minY + 66, 11, .semibold, hex("#2975e0"))
        if let h = spec.heading { txt(h, x, win.minY + 90, 26, .bold, hex("#1d1d1f"), mw) }
        for (i, line) in (spec.intro ?? []).enumerated() { txt(line, x, win.minY + 138 + CGFloat(i) * 24, 15, .regular, hex("#3a3a3c"), mw) }
        fillRR(cg, CGRect(x: x - 12, y: win.minY + 206, width: mw + 24, height: 80), 10, hex("#f5f8ff"))
        strokeRR(cg, CGRect(x: x - 12, y: win.minY + 206, width: mw + 24, height: 80), 10, hex("#d1e0fa"), 1)
        for (i, line) in (spec.callout ?? []).enumerated() { txt(line, x + 4, win.minY + 224 + CGFloat(i) * 24, 15, .medium, hex("#1d1d1f"), mw - 8) }
        if let lt = spec.listTitle { txt(lt, x, win.minY + 314, 18, .bold) }
        for (i, line) in (spec.lines ?? []).enumerated() { txt(line, x, win.minY + 354 + CGFloat(i) * 42, 15, .regular, hex("#2c2c2e"), mw) }
    }

    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(name).png"), options: .atomic)
    print("Wrote \(name).png")
}
