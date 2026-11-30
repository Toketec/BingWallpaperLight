import Foundation

@MainActor
protocol WallpaperActions {
    func apply(_ wallpaper: Wallpaper, target: DisplayTarget) async throws
    func download(_ wallpaper: Wallpaper) async throws -> ArchiveReceipt
    func reveal(receipt: ArchiveReceipt) async throws
}

struct ArchiveReceipt: Equatable, Sendable {
    enum Disposition: Equatable, Sendable {
        case saved
        case reused
    }

    let wallpaperID: WallpaperID
    let fileURL: URL
    let disposition: Disposition
}

enum GalleryOperation: Hashable {
    case apply
    case download
    case reveal
}

enum GalleryOperationState: Equatable {
    case idle
    case inProgress
    case applied(displayName: String)
    case downloaded(ArchiveReceipt)
    case revealed
    case cancelled
    case failed(String)
}
