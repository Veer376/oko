#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// The installer window shows the icon, the way to the Applications folder, and the folder
// (Design/SIGNATURE.md, "Small marks"). Finder draws the two icons and their names; this
// draws the ground and the way, as Oko's own pen would.
//
//   ground  #000 everywhere. Finder writes names in black under Light and in white under
//           Dark, so on pure black the names vanish in Light (the picture says it) and read
//           as ink in Dark.
//   way     a dotted curve leaving the Oko icon, growing and brightening along the pen's
//           Glacier palette, into a hand loop around the folder: the ring Oko draws on
//           screen (StagePenRenderer.handLoop: superellipse, 34° overshoot, 3° lean).
//           The loop stays above the folder's name, so a white name in Dark is never crossed.
//
// Geometry is in points; scripts/build-dmg.py places the icons at the same points.

let artW: CGFloat = 600
// Taller than any window: a Finder without a tab bar shows about 34 pt more at the bottom.
let artH: CGFloat = 520
let appIconPos = CGPoint(x: 160, y: 182)
let appsIconPos = CGPoint(x: 440, y: 182)
let iconSize: CGFloat = 104

// The loop around the folder: wide enough to clear the folder, short enough to stay above
// its name (Finder's label starts about 56 pt below the icon's centre at icon size 104).
let loopCenter = CGPoint(x: appsIconPos.x, y: appsIconPos.y - 2)
let loopRadii = CGSize(width: 66, height: 50)

// The pen's default palette (PointerPalette.glacier).
let glacier: [UInt32] = [0x5067FF, 0x1598FF, 0x00D9FF, 0x51FFDC, 0xBCFFF5]

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A colour along the palette at `t` in 0...1.
func glacierColor(_ t: CGFloat, alpha: CGFloat = 1) -> CGColor {
    let scaled = max(0, min(1, t)) * CGFloat(glacier.count - 1)
    let i = min(Int(scaled), glacier.count - 2), f = scaled - CGFloat(i)
    func channel(_ hex: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((hex >> shift) & 0xFF) / 255 }
    let a = glacier[i], b = glacier[i + 1]
    return CGColor(srgbRed: channel(a, 16) + (channel(b, 16) - channel(a, 16)) * f,
                   green: channel(a, 8) + (channel(b, 8) - channel(a, 8)) * f,
                   blue: channel(a, 0) + (channel(b, 0) - channel(a, 0)) * f, alpha: alpha)
}

func makeBitmap(scale s: CGFloat, draw: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(artW * s), pixelsHigh: Int(artH * s),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    // Top-left origin, as Finder positions icons.
    cg.translateBy(x: 0, y: artH * s)
    cg.scaleBy(x: s, y: -s)
    draw(cg)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// The pen's hand loop (StagePenRenderer.handLoop), with the same tuning.
func handLoop(center: CGPoint, rx: CGFloat, ry: CGFloat, start: Double, steps: Int = 160) -> [CGPoint] {
    let sweep = Double.pi * 2 + 34 * .pi / 180, grow = 0.08, tilt = -3 * Double.pi / 180
    let exponent = 2.0 / 2.6
    return (0...steps).map { i in
        let f = Double(i) / Double(steps), a = start + sweep * f
        let scale = 1.0 - grow * 0.5 + grow * f
        let c = cos(a), s = sin(a)
        let lx = Double(rx) * scale * (c >= 0 ? 1 : -1) * pow(abs(c), exponent)
        let ly = Double(ry) * scale * (s >= 0 ? 1 : -1) * pow(abs(s), exponent)
        return CGPoint(x: Double(center.x) + lx * cos(tilt) - ly * sin(tilt),
                       y: Double(center.y) + lx * sin(tilt) + ly * cos(tilt))
    }
}

// The loop starts on its left side, where the dotted curve arrives, and is drawn clockwise
// over the top, as a hand circles something it has just reached.
let loopStart = Double.pi * 0.96
let loop = handLoop(center: loopCenter, rx: loopRadii.width, ry: loopRadii.height, start: loopStart)

/// The dotted curve: from just right of the Oko icon, up and over, to the loop's start.
func curvePoints(count: Int) -> [CGPoint] {
    let start = CGPoint(x: appIconPos.x + iconSize / 2 + 18, y: appIconPos.y + 2)
    let end = CGPoint(x: loop[0].x - 12, y: loop[0].y - 4)
    let control = CGPoint(x: (start.x + end.x) / 2, y: appIconPos.y - 44)
    return (0..<count).map { i in
        let t = CGFloat(i) / CGFloat(count - 1), u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                       y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
    }
}

func drawArtwork(_ cg: CGContext) {
    cg.setFillColor(color(0x000000))
    cg.fill(CGRect(x: 0, y: 0, width: artW, height: artH))

    // Dots grow and brighten toward the folder; the palette's first half carries them.
    let dots = curvePoints(count: 13)
    for (i, p) in dots.enumerated() {
        let t = CGFloat(i) / CGFloat(dots.count - 1)
        let r = 1.6 + 1.5 * t
        let c = glacierColor(t * 0.55, alpha: 0.38 + 0.6 * t)
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 5, color: c)
        cg.setFillColor(c)
        cg.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        cg.restoreGState()
    }

    // The loop: the palette's second half, thickest at the middle, tapering at both ends
    // like the pen's stroke, with the pen's soft light around it.
    cg.setLineCap(.round)
    for i in 1..<loop.count {
        let f = CGFloat(i) / CGFloat(loop.count - 1)
        let taper = min(1, f / 0.18, (1 - f) / 0.3)
        let c = glacierColor(0.55 + 0.45 * f, alpha: 0.95)
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 6, color: glacierColor(0.55 + 0.45 * f, alpha: 0.55))
        cg.setStrokeColor(c)
        cg.setLineWidth(0.8 + 1.8 * max(0, taper))
        cg.move(to: loop[i - 1]); cg.addLine(to: loop[i])
        cg.strokePath()
        cg.restoreGState()
    }
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    rep.size = NSSize(width: artW, height: artH) // points, so the 2x file carries 144 dpi
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "OkoDMG", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

/// Light only where the way is drawn: the curve and the loop, with their glow. Under the
/// icons' names (where Finder writes black in Light) the ground stays pure black.
func selfTest(_ rep: NSBitmapImageRep, scale s: CGFloat) {
    precondition(rep.pixelsWide == Int(artW * s) && rep.pixelsHigh == Int(artH * s), "Wrong size")
    let curve = curvePoints(count: 13)
    let xs = curve.map(\.x) + loop.map(\.x), ys = curve.map(\.y) + loop.map(\.y)
    let drawn = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        .insetBy(dx: -14, dy: -14)
    let names = [appIconPos, appsIconPos].map { CGRect(x: $0.x - 60, y: $0.y + 58, width: 120, height: 22) }
    precondition(names.allSatisfy { !$0.intersects(drawn.insetBy(dx: 8, dy: 8)) }, "The way reaches a name")
    var stray = 0, lit = 0
    for py in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        for px in stride(from: 0, to: rep.pixelsWide, by: 2) {
            var p = [Int](repeating: 0, count: 4)
            rep.getPixel(&p, atX: px, y: py)
            guard p[0] + p[1] + p[2] > 0 else { continue }
            if drawn.contains(CGPoint(x: CGFloat(px) / s, y: CGFloat(py) / s)) { lit += 1 } else { stray += 1 }
        }
    }
    precondition(stray == 0, "Found \(stray) lit pixels outside the way")
    precondition(lit > Int(200 * s * s), "The way is missing")
    print("SELF_TEST_OK: \(rep.pixelsWide)x\(rep.pixelsHigh) way=\(lit) stray=0")
}

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 && !args[1].hasPrefix("--") ? args[1] : "Design/installer", isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let bg1x = makeBitmap(scale: 1, draw: drawArtwork)
let bg2x = makeBitmap(scale: 2, draw: drawArtwork)
if args.contains("--self-test") { selfTest(bg1x, scale: 1); selfTest(bg2x, scale: 2) }
try savePNG(bg1x, to: outDir.appendingPathComponent("dmg-background.png"))
try savePNG(bg2x, to: outDir.appendingPathComponent("dmg-background@2x.png"))
print("WROTE_ASSETS: \(outDir.path)/dmg-background.png, dmg-background@2x.png")
