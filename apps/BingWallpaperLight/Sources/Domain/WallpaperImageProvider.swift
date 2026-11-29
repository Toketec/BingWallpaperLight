import Foundation

protocol WallpaperImageProvider: Sendable {
    func asset(for wallpaper: Wallpaper, variant: WallpaperVariant) async throws -> WallpaperAsset
}

enum WallpaperVariant: String, Hashable, Sendable {
    case thumbnail = "400x240"
    case browse = "1280x720"
    case uhd = "UHD"

    var minimumDimensions: PixelDimensions {
        switch self {
        case .thumbnail: return PixelDimensions(width: 400, height: 240)
        case .browse: return PixelDimensions(width: 1280, height: 720)
        case .uhd: return PixelDimensions(width: 3840, height: 2160)
        }
    }
}

struct PixelDimensions: Equatable, Sendable {
    let width: Int
    let height: Int
}

struct WallpaperAsset: Equatable, Sendable {
    let localURL: URL
    let imageID: String
    let variant: WallpaperVariant
    let dimensions: PixelDimensions
}

enum WallpaperImageError: LocalizedError, Equatable, Sendable {
    case invalidImageID
    case transport
    case invalidResponse
    case httpStatus(Int)
    case invalidJPEG
    case insufficientResolution
    case unexpectedResolution
    case originalUnavailable
    case cacheWriteFailed

    var errorDescription: String? {
        switch self {
        case .originalUnavailable:
            return "这张壁纸的 Bing 4K 原图暂不可用。"
        case .cacheWriteFailed:
            return "无法写入本地图片缓存，请重试。"
        default:
            return "暂时无法读取壁纸图片，请重试。"
        }
    }
}
