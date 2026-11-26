import AppKit
import SwiftUI
import XCTest
@testable import IslandCore
@testable import IslandUI

@MainActor
final class BespokeIconsVisualTests: XCTestCase {
    func testRenderAllBespokeIconsContactSheet() throws {
        let ink = Color(nsColor: IslandDesignTokens.signatureInk)

        @ViewBuilder
        func tile(_ title: String, lightBg: Bool = false, @ViewBuilder content: () -> some View) -> some View {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(lightBg ? ink : Color.black)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ink.opacity(0.16), lineWidth: 1))
                        .frame(width: 84, height: 84)
                    content()
                        .foregroundStyle(lightBg ? Color.black : ink)
                        .scaleEffect(3.0)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink.opacity(0.8))
            }
        }

        let sheet = VStack(spacing: 18) {
            HStack(spacing: 16) {
                tile("Think·20") { SignatureThinkingIcon.frame(time: 0.42, live: true, engaged: false, reduced: false, style: .gradient(nil), size: 20) }
                tile("Pen·Ring") { SignaturePenStrokeIcon.frame(time: 0.55, live: true, engaged: false, reduced: false, size: 20) }
                tile("Pen·Wave") { SignaturePenStrokeIcon.frame(time: 2.25, live: true, engaged: false, reduced: false, size: 20) }
                tile("Wait·Hover") { SignatureWaitIcon.frame(time: 0.65, live: true, matched: false, reduced: false, size: 20) }
                tile("Wait·Click") { SignatureWaitIcon.frame(time: 0.14, live: true, matched: true, reduced: false, size: 20) }
            }
            HStack(spacing: 16) {
                tile("Type·20") { SignatureTypeIcon.frame(time: 0.92, live: true, engaged: false, reduced: false, size: 20) }
                tile("Insert·20") { SignatureInsertIcon.frame(time: 0.50, live: true, reduced: false, size: 20) }
                tile("Keycap·20") { SignatureKeycapIcon.frame(time: 0.18, live: true, engaged: false, reduced: false, size: 20) }
                tile("Copy·✓") { SignatureCopyIcon(engaged: false, copied: true, size: 20) }
                tile("Pointer·20") { SignaturePointerIcon.frame(time: 0.14, live: true, engaged: false, reduced: false, size: 20) }
            }
            HStack(spacing: 16) {
                tile("Bento·Live·20") { SignatureCanvasIcon.frame(time: 0.72, live: true, engaged: false, reduced: false, size: 20) }
                tile("Bento·Set·20") { SignatureCanvasIcon.frame(time: 0.0, live: false, engaged: false, reduced: false, size: 20) }
                tile("Bento·Live·14") { SignatureCanvasIcon.frame(time: 0.72, live: true, engaged: false, reduced: false, size: 14) }
                tile("Bento·Set·14") { SignatureCanvasIcon.frame(time: 0.0, live: false, engaged: false, reduced: false, size: 14) }
                tile("Bento·Mid·20") { SignatureCanvasIcon.frame(time: 0.34, live: true, engaged: false, reduced: false, size: 20) }
            }
        }
        .padding(22)
        .background(Color(red: 0.04, green: 0.04, blue: 0.05))
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to render SwiftUI icon contact sheet")
            return
        }
        let url = URL(fileURLWithPath: "/tmp/oko_swift_icons_sheet.png")
        try png.write(to: url)
        XCTAssertGreaterThan(png.count, 5_000)
    }

    func testRenderInsideNotchTimelineSpecimen() throws {
        let block1 = IslandActivityBlock(
            id: "b1", status: .completed,
            items: [
                IslandWorkActivity(id: "r1", title: "Read Q4-metrics.csv", symbol: "doc.text", status: "completed")
            ],
            activeTitle: "Thinking", settledTitle: "Worked"
        )
        let block2 = IslandActivityBlock(
            id: "b2", status: .working,
            items: [
                IslandWorkActivity(id: "o1", title: "Circled Export", symbol: "pencil.tip", status: "completed"),
                IslandWorkActivity(id: "o2", title: "Presenting Q4 Revenue", symbol: "rectangle.3.group", status: "inProgress")
            ],
            activeTitle: "Presenting", settledTitle: "Presented"
        )
        let failedBlock = IslandActivityBlock(
            id: "b3", status: .failed,
            items: [
                IslandWorkActivity(id: "f1", title: "Couldn’t click Save", symbol: "cursorarrow.click", status: "failed")
            ],
            activeTitle: "Guiding", settledTitle: "Guided"
        )

        let specimen = VStack(alignment: .leading, spacing: 12) {
            IslandRequestText(text: "Walk me through Q4 revenue and export the PDF", availableWidth: 360)
            IslandActivityRow(block: block1, isLive: true)
            Text("Here’s the Q4 breakdown — I’ve opened the dashboard beside your window and highlighted Export.")
                .font(SignatureTypography.font(size: 13))
                .foregroundStyle(IslandNotchStyle.text)
            IslandKeptCanvasPill(canvas: IslandCanvasRef(id: "q4", title: "Q4 Revenue"), focus: {})
            IslandActivityRow(block: block2, isLive: true)
            IslandUserActionEcho(action: IslandUserAction(verb: "Clicked", target: "Save", appName: "Preview"))
            IslandActivityRow(block: failedBlock, isLive: true)
        }
        .padding(18)
        .frame(width: 396)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .padding(14)
        .background(Color(red: 0.06, green: 0.06, blue: 0.07))
        .foregroundStyle(IslandNotchStyle.text)
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: specimen)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to render Inside-the-Notch timeline specimen")
            return
        }
        let url = URL(fileURLWithPath: "/tmp/oko_inside_timeline_specimen.png")
        try png.write(to: url)
        XCTAssertGreaterThan(png.count, 8_000)
    }

    /// Renders EVERY Inside-the-Notch timeline state into a 2x4 contact sheet for pixel-by-pixel verification.
    func testRenderAllExpandedNotchStatesMatrix() throws {
        @ViewBuilder
        func stateCard(_ badge: String, @ViewBuilder body: () -> some View) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(badge)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.62))
                VStack(alignment: .leading, spacing: 10) {
                    body()
                }
                .padding(16)
                .frame(width: 380, alignment: .leading)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            }
        }

        @ViewBuilder
        func prose(_ text: String) -> some View {
            Text(text)
                .font(SignatureTypography.font(size: 13))
                .foregroundStyle(IslandNotchStyle.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        let matrix = VStack(alignment: .leading, spacing: 20) {
            // Row 1: Thinking, Working Block 1, Dual Guiding + Wait, Dual Presenting Canvas (Bento)
            HStack(alignment: .top, spacing: 18) {
                stateCard("1 · THINKING (EMPTY BLOCK 1)") {
                    IslandRequestText(text: "Summarize our Q4 revenue variance", availableWidth: 348)
                    IslandActivityRow(
                        block: IslandActivityBlock(id: "s1", status: .working, items: []),
                        isLive: true
                    )
                }
                stateCard("2 · WORKING BLOCK 1 LIVE (PRE-ANSWER)") {
                    IslandRequestText(text: "Summarize our Q4 revenue variance", availableWidth: 348)
                    IslandActivityRow(
                        block: IslandActivityBlock(id: "s2", status: .working, items: [
                            IslandWorkActivity(id: "t1", title: "Read Q4-metrics.csv", symbol: "doc.text", status: "completed"),
                            IslandWorkActivity(id: "t2", title: "Searching release notes", symbol: "magnifyingglass", status: "inProgress")
                        ]),
                        isLive: true
                    )
                }
                stateCard("3 · DUAL BLOCKS: GUIDING + WAIT_FOR") {
                    IslandRequestText(text: "Help me export this PDF", availableWidth: 348)
                    IslandActivityRow(
                        block: IslandActivityBlock(id: "s3a", status: .completed, items: [
                            IslandWorkActivity(id: "r1", title: "Checked window layout", symbol: "doc.text", status: "completed")
                        ]),
                        isLive: true
                    )
                    prose("Click the highlighted Export button, then hit Save.")
                    IslandActivityRow(
                        block: IslandActivityBlock(
                            id: "s3b", status: .working,
                            items: [
                                IslandWorkActivity(id: "o1", title: "Circled Export", symbol: "pencil.tip", status: "completed"),
                                IslandWorkActivity(id: "o2", title: "Waiting for click on Save", symbol: "wait.cursor", status: "inProgress")
                            ],
                            activeTitle: "Guiding", settledTitle: "Guided"
                        ),
                        isLive: true
                    )
                }
                stateCard("4 · DUAL BLOCKS: PRESENTING CANVAS (BENTO)") {
                    IslandRequestText(text: "Show Q4 revenue by region", availableWidth: 348)
                    IslandActivityRow(
                        block: IslandActivityBlock(id: "s4a", status: .completed, items: [
                            IslandWorkActivity(id: "r2", title: "Read Q4-metrics.csv", symbol: "doc.text", status: "completed")
                        ]),
                        isLive: true
                    )
                    prose("Revenue grew 18% QoQ led by Enterprise. I’ve opened the dashboard beside your window.")
                    IslandKeptCanvasPill(canvas: IslandCanvasRef(id: "q4", title: "Q4 Revenue"), focus: {})
                    IslandActivityRow(
                        block: IslandActivityBlock(
                            id: "s4b", status: .working,
                            items: [
                                IslandWorkActivity(id: "c1", title: "Presenting Q4 Revenue", symbol: "rectangle.3.group", status: "inProgress")
                            ],
                            activeTitle: "Presenting", settledTitle: "Presented"
                        ),
                        isLive: true
                    )
                }
            }

            // Row 2: Desktop Actions, Settled + User Action Echo, Draft Card (insert_here), Failed & Stopped
            HStack(alignment: .top, spacing: 18) {
                stateCard("5 · DESKTOP ACTIONS (STRICT 1 LIVE)") {
                    IslandRequestText(text: "Save this as Q4-review.pdf", availableWidth: 348)
                    prose("Opening the export sheet and saving the file for you.")
                    IslandActivityRow(
                        block: IslandActivityBlock(
                            id: "s5", status: .working,
                            items: [
                                IslandWorkActivity(id: "d1", title: "Pressed ⌘⇧E", symbol: "command", status: "completed"),
                                IslandWorkActivity(id: "d2", title: "Typed “Q4-review.pdf”", symbol: "keyboard", status: "completed"),
                                IslandWorkActivity(id: "d3", title: "Clicking Save", symbol: "cursorarrow.click", status: "inProgress")
                            ],
                            activeTitle: "Working", settledTitle: "Worked"
                        ),
                        isLive: true
                    )
                }
                stateCard("6 · SETTLED + USER ACTION ECHO") {
                    IslandActivityRow(
                        block: IslandActivityBlock(id: "s6a", status: .completed, items: [
                            IslandWorkActivity(id: "r3", title: "Read Q4-metrics.csv", symbol: "doc.text", status: "completed")
                        ]),
                        isLive: true
                    )
                    prose("Click Save to finish exporting your Q4 report.")
                    IslandKeptCanvasPill(canvas: IslandCanvasRef(id: "q4", title: "Q4 Revenue"), focus: {})
                    IslandActivityRow(
                        block: IslandActivityBlock(
                            id: "s6b", status: .completed,
                            items: [
                                IslandWorkActivity(id: "o3", title: "Circled Save", symbol: "pencil.tip", status: "completed")
                            ],
                            activeTitle: "Guiding", settledTitle: "Guided"
                        ),
                        isLive: true
                    )
                    IslandUserActionEcho(action: IslandUserAction(verb: "Clicked", target: "Save", appName: "Preview"))
                    IslandUserActionEcho(action: IslandUserAction(verb: "Pressed", target: "⌘S", appName: "Figma"))
                }
                stateCard("7 · INSERT_HERE DRAFT CARD") {
                    IslandRequestText(text: "Draft a quick reply to Alex", availableWidth: 348)
                    IslandActivityRow(
                        block: IslandActivityBlock(id: "s7a", status: .completed, items: [
                            IslandWorkActivity(id: "r4", title: "Read Mail thread", symbol: "doc.text", status: "completed")
                        ]),
                        isLive: true
                    )
                    IslandDraftCard(
                        draft: IslandDraft(
                            text: "Hi Alex, Q4 numbers are finalized and exported to Q4-review.pdf. Ready whenever you are.",
                            status: "Inserted in Mail",
                            outcome: .inserted
                        ),
                        copy: { true }
                    )
                }
                stateCard("8 · FAILED (EXPANDED) & STOPPED (COLLAPSED)") {
                    prose("Tried clicking the Save button in Preview.")
                    IslandActivityRow(
                        block: IslandActivityBlock(
                            id: "s8a", status: .failed,
                            items: [
                                IslandWorkActivity(id: "f1", title: "Circled Save", symbol: "pencil.tip", status: "completed"),
                                IslandWorkActivity(id: "f2", title: "Couldn’t click Save", symbol: "cursorarrow.click", status: "failed")
                            ],
                            activeTitle: "Guiding", settledTitle: "Guided"
                        ),
                        isLive: true
                    )
                    IslandActivityRow(
                        block: IslandActivityBlock(
                            id: "s8b", status: .interrupted,
                            items: [
                                IslandWorkActivity(id: "i1", title: "Presenting Q4 Revenue", symbol: "rectangle.3.group", status: "completed")
                            ],
                            activeTitle: "Presenting", settledTitle: "Presented"
                        ),
                        isLive: true
                    )
                }
            }
        }
        .padding(24)
        .background(Color(red: 0.05, green: 0.05, blue: 0.06))
        .foregroundStyle(IslandNotchStyle.text)
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: matrix)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to render expanded notch states matrix")
            return
        }
        let url = URL(fileURLWithPath: "/tmp/oko_verify_expanded_states.png")
        try png.write(to: url)
        XCTAssertGreaterThan(png.count, 20_000)
    }

    /// Renders EVERY compact notch right-wing state at true 37 pt notch scale so we can verify fit, bleed, and contrast.
    func testRenderAllCompactNotchWingStates() throws {
        let ink = Color(nsColor: IslandDesignTokens.signatureInk)

        @ViewBuilder
        func notchStrip(_ label: String, @ViewBuilder rightWing: () -> some View) -> some View {
            HStack(spacing: 16) {
                Text(label)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink.opacity(0.72))
                    .frame(width: 170, alignment: .trailing)
                // Simulated physical notch shell (height 37 pt, left eyes + center camera + right live wing)
                HStack(spacing: 0) {
                    SignatureEyes(state: .idle)
                        .frame(width: 24, height: 14)
                        .frame(width: 34, height: 37)
                    Rectangle()
                        .fill(Color.black)
                        .frame(width: 140, height: 37)
                    rightWing()
                        .frame(width: CompactWingMotion.markWidth, height: CompactWingMotion.markHeight)
                        .foregroundStyle(ink)
                        .frame(width: 34, height: 37)
                }
                .background(Color.black, in: UnevenRoundedRectangle(
                    topLeadingRadius: 0, bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: 0
                ))
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0, bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: 0
                    ).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                )
            }
        }

        let sheet = VStack(alignment: .leading, spacing: 12) {
            notchStrip("1 · Thinking") {
                SignatureThinkingIcon.frame(time: 0.42, live: true, engaged: false, reduced: false, style: .gradient(nil), size: 20)
            }
            notchStrip("2 · Sketching (Ring)") {
                SignaturePenStrokeIcon.frame(time: 0.55, live: true, engaged: false, reduced: false, size: 20)
            }
            notchStrip("3 · Presenting (Bento)") {
                SignatureCanvasIcon.frame(time: 0.0, live: true, engaged: false, reduced: false, size: 20)
            }
            notchStrip("4 · Waiting (Hover)") {
                SignatureWaitIcon.frame(time: 0.65, live: true, matched: false, reduced: false, size: 20)
            }
            notchStrip("5 · Wait Matched") {
                SignatureWaitIcon.frame(time: 0.14, live: true, matched: true, reduced: false, size: 20)
            }
            notchStrip("6 · Clicking") {
                SignaturePointerIcon.frame(time: 0.14, live: true, engaged: false, reduced: false, size: 20)
            }
            notchStrip("7 · Typing") {
                SignatureTypeIcon.frame(time: 0.92, live: true, engaged: false, reduced: false, size: 20)
            }
            notchStrip("8 · Pressing Key") {
                SignatureKeycapIcon.frame(time: 0.18, live: true, engaged: false, reduced: false, size: 20)
            }
        }
        .padding(22)
        .background(Color(red: 0.14, green: 0.16, blue: 0.20))
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to render compact notch wing states")
            return
        }
        let url = URL(fileURLWithPath: "/tmp/oko_verify_compact_states.png")
        try png.write(to: url)
        XCTAssertGreaterThan(png.count, 10_000)
    }
}
