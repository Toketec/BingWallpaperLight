import Foundation
import OSLog

struct WallpaperAgentInstallation {
    private static let label = "com.bingwallpaperlight.mac.daily-user"
    private let files = FileManager.default
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "agent-installation")
    let store = WallpaperAutomationStore(directory: WallpaperAutomationStore.userDirectory)

    private var domain: String { "gui/\(getuid())" }
    private var service: String { "\(domain)/\(Self.label)" }
    private var manifest: URL {
        URL.homeDirectory.appendingPathComponent("Library/LaunchAgents/\(Self.label).plist")
    }

    func reconcile() {
        do {
            try files.createDirectory(at: store.directory, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
            let request = try store.read()
            if request.backgroundUpdateRequested == true {
                let result = try request.mode == .daily ? enable() : disable()
                try store.report(result, matching: request)
            } else if request.mode == .daily {
                try store.report(status(), matching: request)
            }
        } catch {
            logger.error("Unable to manage the user's wallpaper agent: \(String(describing: type(of: error)), privacy: .public)")
            try? store.report(.unavailable)
        }
    }

    private func enable() throws -> WallpaperBackgroundStatus {
        guard !isDisabled else { return .requiresApproval }
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath(),
              !executable.pathComponents.contains("AppTranslocation") else { return .unavailable }

        let program = [executable.path, "--run"]
        if isLoaded {
            let configuration = try? Data(contentsOf: manifest)
            let plist = configuration.flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            if (plist?["ProgramArguments"] as? [String]) == program {
                _ = launchctl(["kickstart", service])
                return .enabled
            }
            guard launchctl(["bootout", service]).succeeded else { return .unavailable }
        }

        try files.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": program,
            "LimitLoadToSessionType": "Aqua",
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "AssociatedBundleIdentifiers": ["com.bingwallpaperlight.mac"],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: manifest, options: .atomic)
        if launchctl(["bootstrap", domain, manifest.path]).succeeded { return .enabled }
        return status()
    }

    private func disable() throws -> WallpaperBackgroundStatus {
        if isLoaded, !launchctl(["bootout", service]).succeeded {
            return .unavailable
        }
        if files.fileExists(atPath: manifest.path) { try files.removeItem(at: manifest) }
        return .notRegistered
    }

    private func status() -> WallpaperBackgroundStatus {
        if isDisabled { return .requiresApproval }
        if isLoaded { return .enabled }
        return files.fileExists(atPath: manifest.path) ? .requiresApproval : .notRegistered
    }

    private var isLoaded: Bool { launchctl(["print", service]).succeeded }

    private var isDisabled: Bool {
        let result = launchctl(["print-disabled", domain], capture: true)
        return result.output.contains("\"\(Self.label)\" => disabled")
    }

    private func launchctl(_ arguments: [String], capture: Bool = false) -> (succeeded: Bool, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = capture ? pipe : FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (false, "") }
        let output = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: output, as: UTF8.self))
    }
}
