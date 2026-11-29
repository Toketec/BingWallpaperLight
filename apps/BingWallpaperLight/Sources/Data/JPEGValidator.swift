import Foundation
import ImageIO
import UniformTypeIdentifiers

enum JPEGValidator {
    static func validate(_ file: URL, as variant: WallpaperVariant) throws -> PixelDimensions {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              CGImageSourceGetType(source) == (UTType.jpeg.identifier as CFString),
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              hasEndOfImageMarker(file) else {
            throw WallpaperImageError.invalidJPEG
        }

        let dimensions = PixelDimensions(width: width, height: height)
        let minimum = variant.minimumDimensions
        guard width >= minimum.width, height >= minimum.height else {
            throw WallpaperImageError.insufficientResolution
        }
        guard variant == .uhd || dimensions == minimum else {
            throw WallpaperImageError.unexpectedResolution
        }

        let decodingOptions = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard CGImageSourceCreateImageAtIndex(source, 0, decodingOptions) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw WallpaperImageError.invalidJPEG
        }

        return dimensions
    }

    private static func hasEndOfImageMarker(_ file: URL) -> Bool {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let size = try handle.seekToEnd()
            guard size >= 2 else { return false }
            try handle.seek(toOffset: size - 2)
            return try handle.read(upToCount: 2) == Data([0xff, 0xd9])
        } catch {
            return false
        }
    }
}
