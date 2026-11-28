import Foundation
import ImageIO

/// Captured context only. User-attached images retain their original encoding.
enum HarnessScreenshot {
    struct Encoded {
        let bytes: Data
        let width: Int
        let height: Int
    }

    /// What the app sends. Measured 28 Nov 2026: 0.6 is about a quarter smaller (docs/oko-harness/REQUEST_PLAN.md).
    static let quality = 0.8

    static func encode(_ png: Data, quality: Double = quality) throws -> Encoded {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(1280, max(width, height)),
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw unreadable }
        try Task.checkCancellation()
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else { throw unreadable }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw unreadable }
        try Task.checkCancellation()
        return .init(bytes: output as Data, width: image.width, height: image.height)
    }

    private static var unreadable: AgentError {
        .localRequestFailed("The captured screenshot could not be prepared. Capture it again.")
    }
}
