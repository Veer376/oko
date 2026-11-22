import AppKit
import SwiftUI
import XCTest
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
                tile("Think·Grad") { SignatureThinkingIcon.frame(time: 0.42, live: true, engaged: false, reduced: false, style: .gradient(nil)) }
                tile("Think·Plain") { SignatureThinkingIcon.frame(time: 0.42, live: true, engaged: false, reduced: false, style: .plain) }
                tile("Pointer") { SignaturePointerIcon.frame(time: 0.14, live: true, engaged: false, reduced: false) }
                tile("Terminal") { SignatureTerminalIcon.frame(time: 0.45, live: true, engaged: false, reduced: false) }
                tile("File·Scan") { SignatureFileIcon.frame(time: 0.72, live: true, engaged: false, reduced: false) }
            }
            HStack(spacing: 16) {
                tile("Tool·Drive") { SignatureToolIcon.frame(time: 0.28, live: true, engaged: false, reduced: false) }
                tile("Copy·Rest") { SignatureCopyIcon(engaged: false, copied: false) }
                tile("Copy·✓") { SignatureCopyIcon(engaged: false, copied: true) }
                tile("Send", lightBg: true) { SignatureSendIcon(engaged: false) }
                tile("Screenshot") { SignatureScreenshotIcon(live: false, engaged: true) }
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
}
