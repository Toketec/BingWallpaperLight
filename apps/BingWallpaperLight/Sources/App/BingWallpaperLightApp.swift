import SwiftUI

@main
@MainActor
struct BingWallpaperLightApp: App {
    @State private var gallery: GalleryModel

    init() {
        let sharedCache = WallpaperCache()
        let images = BingImageProvider(cache: sharedCache)
        let actions = SystemWallpaperActions(
            archive: WallpaperArchive(folderAccess: ArchiveFolderAccess(), images: images),
            desktop: DesktopWallpaperApplier(images: images)
        )
        _gallery = State(initialValue: GalleryModel(
            catalog: CatalogService(cache: sharedCache),
            images: images,
            actions: actions
        ))
    }

    var body: some Scene {
        Window("BingWallpaperLight", id: "gallery") {
            GalleryView(model: gallery)
                .task {
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                        gallery.start()
                    }
                }
        }
        .defaultSize(width: 1120, height: 760)
    }
}

@MainActor
private struct SystemWallpaperActions: WallpaperActions {
    let archive: WallpaperArchive
    let desktop: DesktopWallpaperApplier

    func apply(_ wallpaper: Wallpaper, target: DisplayTarget) async throws {
        try await desktop.apply(wallpaper, target: target)
    }

    func download(_ wallpaper: Wallpaper) async throws -> ArchiveReceipt {
        try await archive.save(wallpaper)
    }

    func reveal(receipt: ArchiveReceipt) async throws {
        try await archive.reveal(receipt)
    }
}
