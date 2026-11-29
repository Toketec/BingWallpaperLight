import AppKit
import Darwin
import OSLog

@main
struct BingWallpaperLightAgent {
    @MainActor
    static func main() {
        let logger = Logger(subsystem: "BingWallpaperLight", category: "agent")
        let installation = WallpaperAgentInstallation()
        guard CommandLine.arguments.dropFirst().contains("--run") else {
            installation.reconcile()
            return
        }
        let store = installation.store
        guard let state = try? store.read() else {
            logger.error("Daily wallpaper agent could not access its settings directory.")
            return
        }
        guard state.mode == .daily else { return }
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let cache = WallpaperCache()
        let runner = AgentRunner(scheduler: DailyWallpaperScheduler(
            store: store, catalog: CatalogService(cache: cache),
            desktop: DesktopWallpaperApplier(images: BingImageProvider(cache: cache))
        ))
        runner.start()
        withExtendedLifetime(runner) { application.run() }
    }
}

@MainActor
private final class AgentRunner {
    private let scheduler: DailyWallpaperScheduler
    private var waiting: Task<Void, Never>?
    private var running = false

    init(scheduler: DailyWallpaperScheduler) {
        self.scheduler = scheduler
    }

    func start() {
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.trigger() }
        }
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.trigger() }
        }
        trigger()
    }

    private func trigger() {
        guard !running else { return }
        waiting?.cancel()
        running = true
        Task { [weak self] in
            guard let self else { return }
            let next = await scheduler.check()
            running = false
            switch next {
            case .stop: Darwin.exit(EXIT_SUCCESS)
            case .retry: schedule(after: 900)
            case .nextDay: schedule(after: max(1, DailyWallpaperScheduler.nextDay(after: .now).timeIntervalSinceNow))
            }
        }
    }

    private func schedule(after delay: TimeInterval) {
        waiting = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                self?.waiting = nil
                self?.trigger()
            } catch {
                return
            }
        }
    }
}
