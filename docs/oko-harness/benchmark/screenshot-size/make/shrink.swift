// Makes a picture smaller exactly as HarnessScreenshot.encode does, but keeps the pixels as a PNG,
// so another program can write them in a format macOS cannot. Usage: swift shrink.swift <png> <long side> <out.png>
import Foundation
import ImageIO

let arguments = CommandLine.arguments
guard arguments.count == 4, let size = Int(arguments[2]),
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
          kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: size, kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arguments[3]) as CFURL, "public.png" as CFString, 1, nil)
else { fatalError("usage: shrink.swift <png> <long side> <out.png>") }
CGImageDestinationAddImage(out, image, nil)
guard CGImageDestinationFinalize(out) else { fatalError("could not write \(arguments[3])") }
