import AppKit

enum ArchiveFolderError: LocalizedError, Equatable {
    case folderUnavailable
    case authorizationFailed

    var errorDescription: String? {
        switch self {
        case .folderUnavailable:
            return "归档目录暂不可用。请点击「下载」重新选择目录。"
        case .authorizationFailed:
            return "无法保存该目录的访问权限，请重新选择一个可写目录。"
        }
    }
}

@MainActor
protocol ArchiveBookmarking {
    func create(for folder: URL) throws -> Data
    func resolve(_ data: Data) throws -> (folder: URL, isStale: Bool)
    func startAccessing(_ folder: URL) -> Bool
    func stopAccessing(_ folder: URL)
}

struct SecurityScopedArchiveBookmarks: ArchiveBookmarking {
    func create(for folder: URL) throws -> Data {
        try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolve(_ data: Data) throws -> (folder: URL, isStale: Bool) {
        var isStale = false
        let folder = try URL(
            resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &isStale
        )
        return (folder, isStale)
    }

    func startAccessing(_ folder: URL) -> Bool { folder.startAccessingSecurityScopedResource() }
    func stopAccessing(_ folder: URL) { folder.stopAccessingSecurityScopedResource() }
}

@MainActor
final class ArchiveFolderAccess {
    nonisolated static let bookmarkKey = "archivedWallpaperDirectoryBookmark"

    private struct Grant {
        let folder: URL
        let bookmark: Data
    }

    private let defaults: UserDefaults
    private let bookmarkKey: String
    private let bookmarks: any ArchiveBookmarking
    private let chooseFolder: @MainActor () async -> URL?
    private var pendingChoice: Task<Data, Error>?

    init() {
        self.defaults = .standard
        self.bookmarkKey = Self.bookmarkKey
        self.bookmarks = SecurityScopedArchiveBookmarks()
        self.chooseFolder = Self.showFolderPicker
    }

    init(
        defaults: UserDefaults,
        bookmarks: any ArchiveBookmarking,
        chooseFolder: @escaping @MainActor () async -> URL?,
        bookmarkKey: String = ArchiveFolderAccess.bookmarkKey
    ) {
        self.defaults = defaults
        self.bookmarkKey = bookmarkKey
        self.bookmarks = bookmarks
        self.chooseFolder = chooseFolder
    }

    func withFolder<Result>(
        allowChoosing: Bool = true,
        _ transaction: (URL) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        let grant: Grant
        if let data = defaults.data(forKey: bookmarkKey), let existing = try? beginAccess(data) {
            grant = existing
            if existing.bookmark != data {
                defaults.set(existing.bookmark, forKey: bookmarkKey)
            }
        } else if allowChoosing {
            let data = try await requestBookmark()
            try Task.checkCancellation()
            grant = try beginAccess(data)
        } else {
            throw ArchiveFolderError.folderUnavailable
        }

        defer { bookmarks.stopAccessing(grant.folder) }
        do {
            return try await transaction(grant.folder)
        } catch ArchiveFolderError.folderUnavailable {
            if defaults.data(forKey: bookmarkKey) == grant.bookmark {
                defaults.removeObject(forKey: bookmarkKey)
            }
            throw ArchiveFolderError.folderUnavailable
        }
    }

    private func beginAccess(_ data: Data) throws -> Grant {
        let resolved: (folder: URL, isStale: Bool)
        do {
            resolved = try bookmarks.resolve(data)
        } catch {
            throw ArchiveFolderError.folderUnavailable
        }
        guard bookmarks.startAccessing(resolved.folder) else { throw ArchiveFolderError.folderUnavailable }

        do {
            try Self.validate(resolved.folder)
            let bookmark = resolved.isStale ? try bookmarks.create(for: resolved.folder) : data
            return Grant(folder: resolved.folder, bookmark: bookmark)
        } catch {
            bookmarks.stopAccessing(resolved.folder)
            throw error
        }
    }

    private func requestBookmark() async throws -> Data {
        if let pendingChoice {
            return try await pendingChoice.value
        }

        let request = Task { @MainActor in
            guard let chosen = await chooseFolder() else { throw CancellationError() }
            // NSOpenPanel starts access before returning the selected URL.
            defer { bookmarks.stopAccessing(chosen) }
            do {
                let data = try bookmarks.create(for: chosen)
                let verified = try beginAccess(data)
                bookmarks.stopAccessing(verified.folder)
                defaults.set(verified.bookmark, forKey: bookmarkKey)
                return verified.bookmark
            } catch {
                throw ArchiveFolderError.authorizationFailed
            }
        }
        pendingChoice = request
        defer { pendingChoice = nil }
        return try await request.value
    }

    private static func validate(_ folder: URL) throws {
        guard folder.isFileURL,
              (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isReadableFile(atPath: folder.path),
              FileManager.default.isWritableFile(atPath: folder.path) else {
            throw ArchiveFolderError.folderUnavailable
        }
    }

    private static func showFolderPicker() async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.title = "选择壁纸归档目录"
        panel.message = "请选择现有归档目录，或新建一个名为 bing wallpaper 的文件夹。"
        panel.prompt = "选取"
        panel.directoryURL = .picturesDirectory

        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }
}
