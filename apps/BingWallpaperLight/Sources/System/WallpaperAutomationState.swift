import Foundation
import Darwin

enum WallpaperChangeMode: String, Codable, Sendable {
    case manual, daily
}

enum WallpaperAutomationFeedback: String, Codable, Sendable {
    case waiting, displayUnavailable, failed, applied, uncertain
}

struct WallpaperAutomationAttempt: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case applying, uncertain
    }

    let date: String
    let imageID: String
    let displayUUID: UUID
    var phase: Phase = .applying
}

struct WallpaperAutomationState: Codable, Equatable, Sendable {
    let schemaVersion: Int
    var mode: WallpaperChangeMode
    var generation: UUID
    var displayUUID: UUID?
    var lastAppliedDate: String?
    var currentAttempt: WallpaperAutomationAttempt?
    var feedback: WallpaperAutomationFeedback?

    static let initial = WallpaperAutomationState(
        schemaVersion: 1, mode: .manual,
        generation: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    )
}

enum WallpaperAutomationStoreError: LocalizedError, Equatable {
    case unavailable, unreadable, unsupportedVersion

    var errorDescription: String? {
        switch self {
        case .unavailable: return "无法访问自动换壁纸所需的共享目录。"
        case .unreadable: return "无法读取或保存自动换壁纸设置。"
        case .unsupportedVersion: return "当前 App 版本无法读取自动换壁纸设置。"
        }
    }
}

struct WallpaperAutomationStore: Sendable {
    private struct Version: Decodable { let schemaVersion: Int }

    struct Transaction {
        fileprivate let file: URL

        func read() throws -> WallpaperAutomationState {
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return .initial
            } catch {
                throw WallpaperAutomationStoreError.unreadable
            }

            let decoder = JSONDecoder()
            guard let version = try? decoder.decode(Version.self, from: data) else {
                throw WallpaperAutomationStoreError.unreadable
            }
            guard version.schemaVersion == 1 else { throw WallpaperAutomationStoreError.unsupportedVersion }
            guard let state = try? decoder.decode(WallpaperAutomationState.self, from: data) else {
                throw WallpaperAutomationStoreError.unreadable
            }
            return state
        }

        func write(_ state: WallpaperAutomationState) throws {
            do {
                try JSONEncoder().encode(state).write(to: file, options: .atomic)
            } catch {
                throw WallpaperAutomationStoreError.unreadable
            }
        }
    }

    let directory: URL

    static func inAppGroup(bundle: Bundle) -> WallpaperAutomationStore? {
        guard let identifier = bundle.object(forInfoDictionaryKey: "BWLWallpaperAppGroup") as? String,
              !identifier.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            return nil
        }
        return WallpaperAutomationStore(directory: container)
    }

    func read() throws -> WallpaperAutomationState {
        try withLock { try $0.read() }
    }

    @discardableResult
    func choose(_ mode: WallpaperChangeMode, display: UUID? = nil) throws -> WallpaperAutomationState {
        try withLock { transaction in
            var state = try transaction.read()
            if state.mode != mode || state.displayUUID != display {
                state.mode = mode
                state.displayUUID = display
                state.generation = UUID()
                state.feedback = mode == .daily ? .waiting : nil
                try transaction.write(state)
            }
            return state
        }
    }

    func withLock<Result>(_ operation: (Transaction) throws -> Result) throws -> Result {
        let lock = directory.appendingPathComponent("wallpaper-automation.lock")
        let descriptor = lock.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        }
        guard descriptor >= 0 else { throw WallpaperAutomationStoreError.unavailable }
        defer { Darwin.close(descriptor) }

        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw WallpaperAutomationStoreError.unavailable }
        }
        let file = directory.appendingPathComponent("wallpaper-automation-v1.json")
        return try operation(Transaction(file: file))
    }
}
