import AppKit
import OSLog

enum WallpaperArchiveError: LocalizedError, Equatable {
    case conflictingFile
    case writeFailed
    case receiptUnavailable

    var errorDescription: String? {
        switch self {
        case .conflictingFile:
            return "归档目录已有无效的同名文件。请在访达移走该文件后重试。"
        case .writeFailed:
            return "无法保存 4K 原图，请检查归档目录和磁盘空间后重试。"
        case .receiptUnavailable:
            return "找不到已下载的原图。请在当前归档目录重新下载后再打开。"
        }
    }
}

@MainActor
struct WallpaperArchive {
    private let folderAccess: ArchiveFolderAccess
    private let files: WallpaperArchiveFiles
    private let showInFinder: @MainActor (URL) -> Void

    init(
        folderAccess: ArchiveFolderAccess,
        images: any WallpaperImageProvider,
        showInFinder: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    ) {
        self.folderAccess = folderAccess
        self.files = WallpaperArchiveFiles(images: images)
        self.showInFinder = showInFinder
    }

    func save(_ wallpaper: Wallpaper) async throws -> ArchiveReceipt {
        try await folderAccess.withFolder { folder in
            try await files.save(wallpaper, in: folder)
        }
    }

    func reveal(_ receipt: ArchiveReceipt) async throws {
        try await folderAccess.withFolder(allowChoosing: false) { folder in
            let file = try await files.validatedFile(for: receipt, in: folder)
            try Task.checkCancellation()
            showInFinder(file)
        }
    }
}

private actor WallpaperArchiveFiles {
    private let images: any WallpaperImageProvider
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "archive")

    init(images: any WallpaperImageProvider) {
        self.images = images
    }

    func save(_ wallpaper: Wallpaper, in folder: URL) async throws -> ArchiveReceipt {
        let destination = folder.appendingPathComponent(filename(for: wallpaper.id)).standardizedFileURL
        if try hasValidArchive(at: destination, in: folder) {
            return ArchiveReceipt(wallpaperID: wallpaper.id, fileURL: destination, disposition: .reused)
        }

        let asset = try await images.asset(for: wallpaper, variant: .uhd)
        try Task.checkCancellation()
        if try hasValidArchive(at: destination, in: folder) {
            return ArchiveReceipt(wallpaperID: wallpaper.id, fileURL: destination, disposition: .reused)
        }

        let installed: Bool
        do {
            installed = try UHDFilePublication.copy(from: asset.localURL, to: destination, replacing: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw storageError(in: folder, cause: error)
        }

        if installed {
            return ArchiveReceipt(wallpaperID: wallpaper.id, fileURL: destination, disposition: .saved)
        }
        guard try hasValidArchive(at: destination, in: folder) else { throw WallpaperArchiveError.writeFailed }
        return ArchiveReceipt(wallpaperID: wallpaper.id, fileURL: destination, disposition: .reused)
    }

    func validatedFile(for receipt: ArchiveReceipt, in folder: URL) throws -> URL {
        let destination = folder.appendingPathComponent(filename(for: receipt.wallpaperID)).standardizedFileURL
        guard receipt.fileURL.isFileURL,
              destination.path == receipt.fileURL.standardizedFileURL.path,
              (try? UHDFilePublication.regularFileExists(at: destination)) == true else {
            throw WallpaperArchiveError.receiptUnavailable
        }

        return destination
    }

    private func filename(for identity: WallpaperID) -> String {
        "Bing-\(identity.date.isoDate)-\(identity.market).jpg"
    }

    private func hasValidArchive(at file: URL, in folder: URL) throws -> Bool {
        do {
            guard try UHDFilePublication.regularFileExists(at: file) else { return false }
        } catch UHDFilePublication.FileError.notRegular {
            throw WallpaperArchiveError.conflictingFile
        } catch {
            throw storageError(in: folder, cause: error)
        }
        guard (try? JPEGValidator.validate(file, as: .uhd)) != nil else {
            throw WallpaperArchiveError.conflictingFile
        }
        return true
    }

    private func storageError(in folder: URL, cause: any Error) -> any Error {
        logger.error("Could not publish an archived wallpaper.")
        let posix = (cause as? POSIXError)?.code
        if posix == .EACCES || posix == .EPERM || !FileManager.default.isWritableFile(atPath: folder.path) {
            return ArchiveFolderError.folderUnavailable
        }
        return WallpaperArchiveError.writeFailed
    }
}
