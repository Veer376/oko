import Foundation
import ImageIO

/// Encodes outgoing PNG images (captured screens and image attachments) to bounded JPEGs;
/// staged files on disk remain unchanged.
enum HarnessScreenshot {
    struct Encoded {
        let bytes: Data
        let width: Int
        let height: Int
    }

    /// What the app sends. Measured 28 Nov 2026: 0.6 is about a quarter smaller (docs/oko-harness/REQUEST_PLAN.md).
    static let quality = 0.8
    /// The long side of a picture of the screen, in pixels. At 768 the model misreads small print
    /// (docs/oko-harness/benchmark/screenshot-size/).
    static let screenMaxPixelSize = 1024
    /// The long side of an image the user attached, or a file opened with `view_image`.
    static let maxPixelSize = 1280

    static func encode(_ png: Data, maxPixelSize: Int? = maxPixelSize, quality: Double = quality) throws -> Encoded {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { throw unreadable }
        let targetMax = maxPixelSize.map { min($0, max(width, height)) } ?? max(width, height)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax,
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
