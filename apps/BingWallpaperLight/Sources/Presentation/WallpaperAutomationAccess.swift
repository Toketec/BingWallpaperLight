import AppKit
import ServiceManagement

@MainActor
protocol WallpaperAutomationAccess {
    func withStore<Result>(allowChoosing: Bool, _ operation: (WallpaperAutomationStore) async throws -> Result) async throws -> Result
}

@MainActor
struct UserWallpaperAutomationAccess: WallpaperAutomationAccess {
    private let directory = WallpaperAutomationStore.userDirectory
    private let access = ArchiveFolderAccess(
        defaults: .standard, bookmarks: SecurityScopedArchiveBookmarks(),
        chooseFolder: Self.chooseDirectory, bookmarkKey: "wallpaperAutomationDirectoryBookmark"
    )

    func withStore<Result>(allowChoosing: Bool, _ operation: (WallpaperAutomationStore) async throws -> Result) async throws -> Result {
        try await access.withFolder(allowChoosing: allowChoosing) { folder in
            guard folder.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path else {
                throw ArchiveFolderError.folderUnavailable
            }
            return try await operation(WallpaperAutomationStore(directory: folder))
        }
    }

    private static func chooseDirectory() async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.directoryURL = WallpaperAutomationStore.userDirectory
        panel.title = "授权每日自动换壁纸"
        panel.message = "请选取当前的 Automation 文件夹，以便应用与后台助手共享设置。"
        panel.prompt = "允许访问"
        return await withCheckedContinuation { continuation in
            panel.begin { result in continuation.resume(returning: result == .OK ? panel.url : nil) }
        }
    }
}

@MainActor
protocol WallpaperBackgroundRegistration {
    func run() async throws
    func openSettings()
}

@MainActor
struct SystemWallpaperBackgroundRegistration: WallpaperBackgroundRegistration {
    func run() async throws {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BingWallpaperLightAgent.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = true
        let application = try await NSWorkspace.shared.openApplication(at: helper, configuration: configuration)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(20))
        while !application.isTerminated {
            guard clock.now < deadline else { throw CocoaError(.executableRuntimeMismatch) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
