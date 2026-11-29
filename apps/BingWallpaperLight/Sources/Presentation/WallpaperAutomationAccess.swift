import AppKit
import ServiceManagement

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
