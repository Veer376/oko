import AppKit
import SwiftUI
import MarkdownUI
import SwiftMath

/// Native rendering stays on the main actor. Bounded rasters are reused across
/// streaming revisions and appearance changes; no network or temporary files.
@MainActor
enum MathRendering {
    private final class Rendered: NSObject {
        let image: NSImage?
        init(_ image: NSImage?) { self.image = image }
    }
    private static let images: NSCache<NSString, Rendered> = {
        let cache = NSCache<NSString, Rendered>()
        cache.countLimit = 128; cache.totalCostLimit = 4 * 1_024 * 1_024
        return cache
    }()
    static func content(_ source: String) -> MarkdownContent {
        MarkdownContent(MathMarkdown.project(source, canRender: { formula, standalone in
            guard let image = image(for: formula) else { return false }
            // MarkdownUI embeds images in prose as Text. Only standalone blocks
            // have a horizontal scroll view; never let a wide inline raster clip.
            return standalone || image.size.width <= 280
        }))
    }
    static func image(for formula: MarkdownFormula) -> NSImage? {
        guard formula.withinRenderLimits else { return nil }
        let key = (formula.display ? "display:" : "inline:") + formula.latex
        if let rendered = images.object(forKey: key as NSString) { return rendered.image }
        // Cache parse/size failures too: an unsupported equation must not be
        // reparsed for every subsequent prose delta in the same streamed answer.
        images.setObject(Rendered(nil), forKey: key as NSString)
        let label = MTMathUILabel()
        label.displayErrorInline = false
        label.fontSize = formula.display ? 20 : 15
        label.labelMode = formula.display ? .display : .text
        label.textColor = .black
        label.contentInsets = MTEdgeInsets(top: 3, left: 2, bottom: 3, right: 2)
        label.latex = formula.latex
        guard label.error == nil, label.mathList != nil else { return nil }
        let size = label.fittingSize
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= (formula.display ? 4_096 : 280), size.height <= 512,
              size.width * size.height <= 250_000 else { return nil }
        label.frame.size = CGSize(width: ceil(size.width), height: ceil(size.height))
        label.layoutSubtreeIfNeeded()
        guard let bitmap = label.bitmapImageRepForCachingDisplay(in: label.bounds) else { return nil }
        label.cacheDisplay(in: label.bounds, to: bitmap)
        let image = NSImage(size: label.frame.size)
        image.addRepresentation(bitmap); image.isTemplate = true
        image.accessibilityDescription = "Equation: " + formula.latex
        images.setObject(Rendered(image), forKey: key as NSString, cost: bitmap.bytesPerRow * bitmap.pixelsHigh)
        return image
    }
}

struct MarkdownEquationView: View {
    let formula: MarkdownFormula
    var body: some View {
        if let image = MathRendering.image(for: formula) {
            ScrollView(.horizontal) {
                Image(nsImage: image).renderingMode(.template)
                    .fixedSize().padding(.vertical, 2).id(formula)
            }
            .frame(height: image.size.height + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Equation: " + formula.latex)
            .help(formula.latex)
        } else {
            Text("Equation source: " + formula.latex).font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
        }
    }
}
