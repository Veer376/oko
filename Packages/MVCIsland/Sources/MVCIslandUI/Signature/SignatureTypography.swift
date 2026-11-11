import AppKit
import CoreText
import SwiftUI

public enum SignatureTypography {
    private static let registered: Void = {
        for name in ["Geist-Regular", "Geist-Medium", "Geist-SemiBold", "GeistMono-Regular"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()
    public static func native(size: CGFloat, weight: NSFont.Weight = .regular, mono: Bool = false) -> NSFont {
        _ = registered
        let name = mono ? "GeistMono-Regular" : weight >= .semibold ? "Geist-SemiBold" : weight >= .medium ? "Geist-Medium" : "Geist-Regular"
        return NSFont(name: name, size: size) ?? (mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight))
    }
    public static func font(size: CGFloat, weight: NSFont.Weight = .regular, mono: Bool = false) -> Font {
        Font(native(size: size, weight: weight, mono: mono))
    }
}
