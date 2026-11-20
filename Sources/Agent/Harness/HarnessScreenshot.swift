import Foundation
import ImageIO

/// Captured context only. User-attached images retain their original encoding.
enum HarnessScreenshot {
    struct Encoded {
        let bytes: Data
        let width: Int
        let height: Int
    }

    static func encode(_ png: Data) throws -> Encoded {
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
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw unreadable }
        try Task.checkCancellation()
        return .init(bytes: output as Data, width: image.width, height: image.height)
    }

    private static var unreadable: CodexAgentError {
        .localRequestFailed("The captured screenshot could not be prepared. Capture it again.")
    }
}
