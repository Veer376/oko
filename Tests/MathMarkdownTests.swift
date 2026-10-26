import AppKit
import SwiftUI
import MarkdownUI
import XCTest
@testable import MacVoiceCompanion

@MainActor
final class MathMarkdownTests: XCTestCase {
    func testAllDelimitersAndMixedMarkdown() {
        let cases = [(#"\(x^2\)"#, false), (#"$x^2$"#, false), (#"\[x^2\]"#, true), (#"$$x^2$$"#, true)]
        for (source, display) in cases {
            let projected = MathMarkdown.project(source)
            XCTAssertEqual(projected, "![Equation](\(MarkdownFormula(latex: "x^2", display: display).url))")
        }
        let source = #"**Energy:** \(E=mc^2\), then $x+1$."#
        let projected = MathMarkdown.project(source)
        XCTAssertTrue(projected.hasPrefix("**Energy:** ![Equation]"))
        XCTAssertEqual(projected.components(separatedBy: "companion-math:").count - 1, 2)
        XCTAssertTrue(projected.hasSuffix(")."))
        XCTAssertTrue(MathMarkdown.project("$$\n\\frac{1}{2}\n$$").contains("companion-math://display/"))
    }

    func testCodeDestinationsEscapesCurrencyAndHTMLRemainLiteral() {
        let cases = [
            #"`$x$` and `\(x\)`"#, "before\t`$x$`", "\t$$x$$\n", "```latex\n$$x$$\n```", "~~~\n\\[x\\]\n~~~",
            "    $$x$$\n", #"[label](https://example.com/$x$)"#,
            #"![formula](https://example.com/$x$)"#, #"<https://example.com/$x$>"#,
            #"[id]: https://example.com/$x$"#, #"<span title="$x$">text</span>"#,
            #"\$x\$ and \\(x\\)"#, "It costs $5 and $10 today.", "Pay $5.00.", "$$$x$$$"
        ]
        for source in cases { XCTAssertEqual(MathMarkdown.project(source), source, source) }
        XCTAssertTrue(MathMarkdown.project("`$code$` then $x$").contains("companion-math:"))
        XCTAssertTrue(MathMarkdown.project("é 🧮 `$x$` then $y$").contains("companion-math:"))
        let mixed = MathMarkdown.project("It costs $5, and the result is $x$.")
        XCTAssertTrue(mixed.hasPrefix("It costs $5, and the result is ![Equation]"))
    }

    func testStreamingOnlyRendersCompleteEquationsAndDoesNotSwallowFollowingProse() {
        let source = #"Before \[\frac{1}{2}\] after $x$ done."#
        for index in source.indices {
            let prefix = String(source[..<index])
            if !prefix.contains(#"\]"#) { XCTAssertFalse(MathMarkdown.project(prefix).contains("companion-math:")) }
        }
        XCTAssertTrue(MathMarkdown.project(source).hasSuffix(") done."))
        XCTAssertEqual(MathMarkdown.project(#"Unclosed \[x and $5"#), #"Unclosed \[x and $5"#)
        XCTAssertEqual(MathMarkdown.project(#"Unclosed \[x and $y$"#), #"Unclosed \[x and $y$"#)
        XCTAssertEqual(MathMarkdown.project("$x\ny$"), "$x\ny$")
        XCTAssertTrue(MathMarkdown.project("| Value |\n|---|\n| $x$ |").contains("| ![Equation]"))
        XCTAssertTrue(MathMarkdown.project("> $$x$$").hasPrefix("> ![Equation]"))
        let quote = MathMarkdown.project("> $$\n> \\frac{1}{2}\n> $$")
        XCTAssertTrue(quote.contains(MarkdownFormula(latex: #"\frac{1}{2}"#, display: true).url.absoluteString))
    }

    func testPayloadRoundTripLimitsAndUnsupportedFallback() {
        let formula = MarkdownFormula(latex: #"\frac{α+β}{2} + x_{1}"#, display: true)
        XCTAssertEqual(MarkdownFormula(url: formula.url), formula)
        XCTAssertNil(MarkdownFormula(url: URL(string: "https://display/abcd")!))
        XCTAssertNil(MarkdownFormula(url: URL(string: "companion-math://display/not-valid!!!")!))
        XCTAssertNil(MarkdownFormula(url: URL(string: formula.url.absoluteString + "?remote=1")!))
        XCTAssertFalse(MarkdownFormula(latex: String(repeating: "x", count: 4_097), display: true).withinRenderLimits)
        XCTAssertFalse(MarkdownFormula(latex: String(repeating: "{", count: 65), display: true).withinRenderLimits)
        let source = #"\[\unknowncommand{x}\]"#
        let projected = MathMarkdown.project(source, canRender: { formula, _ in MathRendering.image(for: formula) != nil })
        XCTAssertTrue(projected.contains("Equation source:"))
        XCTAssertTrue(projected.contains(#"\unknowncommand{x}"#))
        XCTAssertFalse(projected.contains("companion-math:"))
        XCTAssertTrue(MathRendering.content("$$" + String(repeating: #"\sqrt"#, count: 129) + "{x}$$").renderPlainText().contains("Equation source:"))
    }

    func testLongEscapedAndRepeatedInputKeepsDelimitersAndFollowingMath() {
        let slashes = String(repeating: "\\", count: 20_000)
        let source = slashes + "literal\n" + String(repeating: "$x$ ", count: 400)
        let projected = MathMarkdown.project(source)
        XCTAssertTrue(projected.hasPrefix(slashes + "literal\n"))
        XCTAssertEqual(projected.components(separatedBy: "companion-math:").count - 1, 400)
        let oversized = "\\[" + String(repeating: "x", count: 4_097) + "\\]"
        XCTAssertEqual(MathMarkdown.project(oversized), oversized)
    }

    func testNativeRendererDrawsFractionsRootsMatricesAndRejectsInvalidInput() throws {
        for latex in [#"x = \frac{-b \pm \sqrt{b^2-4ac}}{2a}"#,
                      #"\sum_{i=1}^{n} i = \frac{n(n+1)}{2}"#,
                      #"\begin{pmatrix}a & b \\ c & d\end{pmatrix}"#] {
            let image = try XCTUnwrap(MathRendering.image(for: .init(latex: latex, display: true)), latex)
            XCTAssertGreaterThan(image.size.width, 20); XCTAssertGreaterThan(image.size.height, 20)
            let bitmap = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)
            var ink = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { ink += 1 }
            }
            XCTAssertGreaterThan(ink, 20, "Equation raster must contain real glyphs")
        }
        XCTAssertNil(MathRendering.image(for: .init(latex: #"\frac{1}{"#, display: true)))
        XCTAssertNil(MathRendering.image(for: .init(latex: #"\notarealcommand{x}"#, display: true)))
    }

    func testPresentationPreservesSourceAndReusesProjection() {
        let presentation = SidePanelPresentation()
        let source = #"The result is \[x=\frac{1}{2}\]."#
        let item = CodexTimelineItem(id: "math", itemID: "math", kind: .assistant, text: source)
        presentation.update(timeline: .init(items: [item]), agent: .init())
        _ = presentation.markdown(for: item); _ = presentation.markdown(for: item)
        XCTAssertEqual(presentation.timeline.items.first?.text, source)
        XCTAssertTrue(MathRendering.content(#"\[x=1\]"#).renderPlainText().contains("Equation"))
        let long = #"a_1+a_2+a_3+a_4+a_5+a_6+a_7+a_8+a_9+a_{10}+a_{11}+a_{12}"#
        XCTAssertTrue(MathRendering.content("Text \\[" + long + "\\] continues.").renderPlainText().contains("Equation source:"))
        XCTAssertFalse(MathRendering.content("\\[" + long + "\\]").renderPlainText().contains("Equation source:"))
    }

    func testCancelledInlineLoadingDoesNotPublishMath() async throws {
        let task = Task { try await SidePanelInlineImageProvider().image(
            with: MarkdownFormula(latex: "x=1", display: false).url, label: "Equation") }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled loading must not return an image") }
        catch is CancellationError { }
    }

    func testLongEquationCanScrollToItsEndThroughSwiftUI() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let formula = MarkdownFormula(latex: #"a_1+a_2+a_3+a_4+a_5+a_6+a_7+a_8+a_9=\sum_{i=1}^{9}a_i"#, display: true)
        let position = MathScrollPosition()
        let host = NSHostingView(rootView: MathScrollFixture(formula: formula, position: position))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderBack(nil)
        defer { window.orderOut(nil) }
        func raster() throws -> Data {
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(30)); host.layoutSubtreeIfNeeded() }
        let start = try raster()
        position.end = true
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(30)); host.layoutSubtreeIfNeeded() }
        let end = try raster()
        XCTAssertNotEqual(start, end, "Public ScrollViewReader must reveal a different part of the long equation")
        let directory = URL(fileURLWithPath: "/tmp/companion-math-evidence", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try start.write(to: directory.appendingPathComponent("equation-start.png"))
        try end.write(to: directory.appendingPathComponent("equation-end.png"))
    }

    /// Actual native MarkdownUI and compact-response fixtures, including asynchronous
    /// inline image loading. No app restart, model call or audio hardware is involved.
    func testMathVisualFixtures() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Native window server unavailable") }
        let source = """
        **Quadratic formula**

        Inline \\(E=mc^2\\) alongside prose. Price: $5.00.

        \\[
        x = \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}
        \\]

        | Quantity | Value |
        |---|---|
        | Half | $\\frac{1}{2}$ |

        $$\\begin{pmatrix}a & b \\\\ c & d\\end{pmatrix}$$

        ```latex
        \\frac{1}{2} is still code
        ```

        $$a_1 + a_2 + a_3 + a_4 + a_5 + a_6 + a_7 + a_8 + a_9 + a_{10} = \\sum_{i=1}^{10} a_i$$

        Unsupported: \\(\\notarealcommand{x}\\).
        """
        let directory = URL(fileURLWithPath: "/tmp/companion-math-evidence", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            let presentation = SidePanelPresentation()
            let item = CodexTimelineItem(id: "math", itemID: "math", kind: .assistant, text: source)
            presentation.update(timeline: .init(items: [item]), agent: .init())
            let view = SidePanelMessageRow(item: item, markdown: presentation.markdown(for: item),
                presentation: presentation, actions: .init(), onPreview: { _ in })
                .padding(16).frame(width: 360)
                .background(dark ? Color.black : Color.white)
                .environment(\.colorScheme, dark ? .dark : .light)
            try await capture(view, width: 360, name: dark ? "panel-dark" : "panel-light", directory: directory)
        }
        try await capture(CompanionNotchResponse(text: source).padding(16).frame(width: 360).background(.black)
            .foregroundStyle(.white), width: 360, name: "compact", directory: directory)
    }

    private func capture<V: View>(_ view: V, width: CGFloat, name: String, directory: URL) async throws {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil) }
        window.orderBack(nil)
        // MarkdownUI loads inline images asynchronously through its public provider.
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(30)); host.layoutSubtreeIfNeeded() }
        let height = host.fittingSize.height
        XCTAssertGreaterThan(height, 200); XCTAssertLessThan(height, 1_200)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent(name + ".png"))
        XCTAssertEqual(host.frame.width, width, "Long equations must scroll, not widen the conversation")
    }
}

@MainActor
private final class MathScrollPosition: ObservableObject { @Published var end = false }
private struct MathScrollFixture: View {
    let formula: MarkdownFormula
    @ObservedObject var position: MathScrollPosition
    var body: some View {
        ScrollViewReader { proxy in
            MarkdownEquationView(formula: formula)
                .onChange(of: position.end) { _, _ in proxy.scrollTo(formula, anchor: .trailing) }
        }.padding(8).background(.white).foregroundStyle(.black)
    }
}
