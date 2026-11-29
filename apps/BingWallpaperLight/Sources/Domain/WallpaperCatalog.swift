import Foundation

protocol WallpaperCatalog: Sendable {
    func latest() async throws -> CatalogPage
    func history(year: Int, month: Int) async throws -> CatalogPage
}

struct CatalogPage: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case fresh
        case stale
        case partial
    }

    let wallpapers: [Wallpaper]
    let status: Status
    let missingDates: [WallpaperDate]
    let issues: [CatalogError]
    var unpublishedDates: [WallpaperDate] = []
}

enum CatalogSource: String, Equatable, Sendable {
    case bing
    case archive
}

enum CatalogError: LocalizedError, Equatable, Sendable {
    case invalidMonth(year: Int, month: Int)
    case transport(CatalogSource)
    case invalidResponse(CatalogSource)
    case httpStatus(CatalogSource, Int)
    case invalidPayload(CatalogSource)

    var errorDescription: String? {
        switch self {
        case .invalidMonth:
            return "月份无效。"
        case .transport, .invalidResponse, .httpStatus:
            return "暂时无法获取壁纸推荐，请重试。"
        case .invalidPayload:
            return "壁纸来源返回的数据无法完整读取，请重试。"
        }
    }
}
