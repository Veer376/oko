// File: StageBackdropSampler.swift
// Samples turn-screenshot luminance under each stage mark to choose light or dark ink.
//
//   DisplaySnapshot.imagePath ──(once per snapshot)──► 64×64 luminance grid
//   StageMark (0...1000 rect) ──► grid box average ──► .onLight (dark ink) | .onDark (light ink)

import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Adaptive ink tone chosen per mark from the backdrop brightness beneath it.
enum StageInkTone: Equatable, Sendable {
    case onDark
    case onLight

    var ink: Color {
        switch self {
        case .onDark: return PenTuning.inkOnDark
        case .onLight: return PenTuning.inkOnLight
        }
    }

    var muted: Color {
        switch self {
        case .onDark: return PenTuning.mutedOnDark
        case .onLight: return PenTuning.mutedOnLight
        }
    }

    var halo: Color {
        switch self {
        case .onDark: return PenTuning.haloOnDark
        case .onLight: return PenTuning.haloOnLight
        }
    }

    var glass: Color {
        switch self {
        case .onDark: return PenTuning.glassOnDark
        case .onLight: return PenTuning.glassOnLight
        }
    }
}

/// Samples brightness from the active turn's captured display image, cached per snapshot.
@MainActor
final class StageBackdropSampler {
    static let lightThreshold: Double = 0.50
    private static let gridSide = 64

    private struct CachedGrid {
        let snapshotID: UUID
        let imagePath: String
        let width: Int
        let height: Int
        /// Perceived luminance (0...1) per pixel in row-major top-to-bottom order.
        let luminance: [Double]
    }

    private var cache: CachedGrid?

    /// Returns `.onLight` (dark ink) when the screenshot under `mark` is bright, else `.onDark`.
    func inkTone(for mark: StageMark, snapshot: DisplaySnapshot?) -> StageInkTone {
        guard let snapshot, let rect = normalizedSampleRect(for: mark) else {
            return .onDark
        }
        return inkTone(forNormalizedRect: rect, snapshot: snapshot)
    }

    /// Samples a normalized `0...1000` top-left rectangle against `snapshot`'s image.
    func inkTone(forNormalizedRect rect: CGRect, snapshot: DisplaySnapshot) -> StageInkTone {
        guard let grid = loadGrid(for: snapshot) else { return .onDark }
        let mean = averageLuminance(in: rect, grid: grid)
        return mean >= Self.lightThreshold ? .onLight : .onDark
    }

    /// Directly samples an in-memory `CGImage` for deterministic testing and previews.
    static func inkTone(forNormalizedRect rect: CGRect, image: CGImage) -> StageInkTone {
        guard let grid = buildGrid(from: image, snapshotID: UUID(), imagePath: "") else {
            return .onDark
        }
        let mean = averageLuminanceStatic(in: rect, grid: grid)
        return mean >= lightThreshold ? .onLight : .onDark
    }

    func invalidate() {
        cache = nil
    }

    private func loadGrid(for snapshot: DisplaySnapshot) -> CachedGrid? {
        if let cache, cache.snapshotID == snapshot.id, cache.imagePath == snapshot.imagePath {
            return cache
        }
        let url = URL(fileURLWithPath: snapshot.imagePath)
        guard FileManager.default.fileExists(atPath: url.path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let built = Self.buildGrid(from: cgImage, snapshotID: snapshot.id, imagePath: snapshot.imagePath) else {
            return nil
        }
        cache = built
        return built
    }

    private static func buildGrid(from image: CGImage, snapshotID: UUID, imagePath: String) -> CachedGrid? {
        let w = gridSide
        let h = gridSide
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        // Bitmap row 0 is already the top of the image when drawn into an unflipped CGContext.
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var lum = [Double](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let r = Double(rgba[i * 4]) / 255.0
            let g = Double(rgba[i * 4 + 1]) / 255.0
            let b = Double(rgba[i * 4 + 2]) / 255.0
            lum[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        return CachedGrid(snapshotID: snapshotID, imagePath: imagePath, width: w, height: h, luminance: lum)
    }

    private func averageLuminance(in rect: CGRect, grid: CachedGrid) -> Double {
        Self.averageLuminanceStatic(in: rect, grid: grid)
    }

    private static func averageLuminanceStatic(in rect: CGRect, grid: CachedGrid) -> Double {
        let minX = max(0.0, min(1.0, Double(rect.minX) / 1000.0))
        let maxX = max(0.0, min(1.0, Double(rect.maxX) / 1000.0))
        let minY = max(0.0, min(1.0, Double(rect.minY) / 1000.0))
        let maxY = max(0.0, min(1.0, Double(rect.maxY) / 1000.0))

        let x0 = max(0, min(grid.width - 1, Int(floor(minX * Double(grid.width)))))
        let x1 = max(x0, min(grid.width - 1, Int(ceil(maxX * Double(grid.width))) - 1))
        let y0 = max(0, min(grid.height - 1, Int(floor(minY * Double(grid.height)))))
        let y1 = max(y0, min(grid.height - 1, Int(ceil(maxY * Double(grid.height))) - 1))

        var sum = 0.0
        var count = 0
        for y in y0...y1 {
            let rowOffset = y * grid.width
            for x in x0...x1 {
                sum += grid.luminance[rowOffset + x]
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0.0
    }

    /// Maps any `StageMark` to a normalized `0...1000` top-left sampling box.
    func normalizedSampleRect(for mark: StageMark) -> CGRect? {
        switch mark {
        case .ring(let x, let y, let w, let h, _),
             .frame(let x, let y, let w, let h, _),
             .highlight(let x, let y, let w, let h, _):
            return CGRect(x: x, y: y, width: max(12, w), height: max(12, h))
        case .arrow(let fx, let fy, let tx, let ty, _),
             .line(let fx, let fy, let tx, let ty, _, _):
            let minX = min(fx, tx)
            let minY = min(fy, ty)
            let w = max(24, abs(tx - fx))
            let h = max(24, abs(ty - fy))
            return CGRect(x: minX, y: minY, width: w, height: h)
        case .point(let x, let y, _), .cursor(let x, let y, _):
            return CGRect(x: x - 20, y: y - 20, width: 40, height: 40)
        case .text(let x, let y, _, _):
            return CGRect(x: x - 60, y: y - 20, width: 120, height: 40)
        case .waitFor(let spec):
            return spec.region
        case .clear:
            return nil
        }
    }
}
