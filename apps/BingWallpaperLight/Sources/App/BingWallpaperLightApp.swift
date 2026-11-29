import SwiftUI

@main
@MainActor
struct BingWallpaperLightApp: App {
    @State private var gallery: GalleryModel
    @State private var dailyWallpaper: DailyWallpaperModeController

    init() {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let automation = isTesting ? nil : WallpaperAutomationStore(directory: WallpaperAutomationStore.userDirectory)
        _dailyWallpaper = State(initialValue: DailyWallpaperModeController(
            store: automation, registration: SystemWallpaperBackgroundRegistration()
        ))
        let sharedCache = WallpaperCache()
        let images = BingImageProvider(cache: sharedCache)
        let actions = SystemWallpaperActions(
            archive: WallpaperArchive(folderAccess: ArchiveFolderAccess(), images: images),
            desktop: DesktopWallpaperApplier(images: images), automation: automation
        )
        _gallery = State(initialValue: GalleryModel(
            catalog: CatalogService(cache: sharedCache),
            images: images,
            actions: actions
        ))
    }

    var body: some Scene {
        Window("BingWallpaperLight", id: "gallery") {
            GalleryView(model: gallery, dailyWallpaper: dailyWallpaper)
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
    let automation: WallpaperAutomationStore?

    func apply(_ wallpaper: Wallpaper, target: DisplayTarget) async throws {
        try await desktop.apply(wallpaper, target: target) { _, install in
            if let automation {
                do {
                    try automation.withLock { _ in try install() }
                    return
                } catch WallpaperAutomationStoreError.unavailable {
                    // Manual application also works before the automation directory is created.
                }
            }
            try install()
        }
    }

    func download(_ wallpaper: Wallpaper) async throws -> ArchiveReceipt {
        try await archive.save(wallpaper)
    }

    func reveal(receipt: ArchiveReceipt) async throws {
        try await archive.reveal(receipt)
    }
}
