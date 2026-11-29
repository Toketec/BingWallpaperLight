import AppKit
import OSLog

enum DesktopWallpaperError: LocalizedError, Equatable {
    case displayUnavailable
    case storageUnavailable
    case systemRejected

    var errorDescription: String? {
        switch self {
        case .displayUnavailable:
            return "原窗口所在屏幕已不可用，请将窗口移到目标屏幕后重试。"
        case .storageUnavailable:
            return "无法准备桌面墙纸文件，请重试。"
        case .systemRejected:
            return "macOS 未能设置该屏幕的桌面墙纸，请重试。"
        }
    }
}

@MainActor
final class DesktopWallpaperApplier {
    typealias SetDesktopImage = @MainActor (URL, DisplayTarget, [NSWorkspace.DesktopImageOptionKey: Any]) throws -> Void

    private struct Request {
        let id: UUID
        let task: Task<Void, Error>
    }

    private let files: DesktopWallpaperFiles
    private let setDesktopImage: SetDesktopImage
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "desktop")
    private var requests: [CGDirectDisplayID: Request] = [:]

    init(
        images: any WallpaperImageProvider,
        directory: URL = URL.applicationSupportDirectory
            .appendingPathComponent("BingWallpaperLight", isDirectory: true)
            .appendingPathComponent("Applied", isDirectory: true),
        setDesktopImage: SetDesktopImage? = nil
    ) {
        self.files = DesktopWallpaperFiles(images: images, directory: directory)
        self.setDesktopImage = setDesktopImage ?? Self.setWithWorkspace
    }

    func apply(_ wallpaper: Wallpaper, target: DisplayTarget) async throws {
        try Task.checkCancellation()
        let id = UUID()
        let previous = requests[target.displayID]?.task
        let task = Task {
            if let previous { _ = await previous.result }
            try Task.checkCancellation()

            let file = try await files.prepare(wallpaper)
            try Task.checkCancellation()
            do {
                try setDesktopImage(file, target, [
                    .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
                    .allowClipping: true
                ])
            } catch let error as DesktopWallpaperError {
                throw error
            } catch {
                logger.error("macOS rejected the desktop image operation.")
                throw DesktopWallpaperError.systemRejected
            }
        }

        requests[target.displayID] = Request(id: id, task: task)
        defer {
            if requests[target.displayID]?.id == id { requests.removeValue(forKey: target.displayID) }
        }

        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func setWithWorkspace(
        _ file: URL, target: DisplayTarget, options: [NSWorkspace.DesktopImageOptionKey: Any]
    ) throws {
        guard let screen = target.resolve() else { throw DesktopWallpaperError.displayUnavailable }
        try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: options)
    }
}

private actor DesktopWallpaperFiles {
    private let images: any WallpaperImageProvider
    private let directory: URL
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "applied-files")

    init(images: any WallpaperImageProvider, directory: URL) {
        self.images = images
        self.directory = directory
    }

    func prepare(_ wallpaper: Wallpaper) async throws -> URL {
        guard BingImageEndpoint.isImageID(wallpaper.imageID) else { throw WallpaperImageError.invalidImageID }
        let destination = directory.appendingPathComponent("\(wallpaper.imageID).jpg")
        if try isPrepared(destination) { return destination }

        let asset = try await images.asset(for: wallpaper, variant: .uhd)
        try Task.checkCancellation()
        if try isPrepared(destination) { return destination }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            _ = try UHDFilePublication.copy(from: asset.localURL, to: destination, replacing: true)
            return destination
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.error("Could not persist the desktop wallpaper image.")
            throw DesktopWallpaperError.storageUnavailable
        }
    }

    private func isPrepared(_ file: URL) throws -> Bool {
        do {
            guard try UHDFilePublication.regularFileExists(at: file) else { return false }
            return (try? JPEGValidator.validate(file, as: .uhd)) != nil
        } catch {
            throw DesktopWallpaperError.storageUnavailable
        }
    }
}
