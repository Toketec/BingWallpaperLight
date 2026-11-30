import AppKit
import OSLog

@MainActor
final class DailyWallpaperScheduler {
    enum NextCheck: Equatable { case stop, retry, nextDay }

    private struct Pending {
        let day: String
        let generation: UUID
        let display: UUID
        let target: DisplayTarget
    }

    private enum Readiness {
        case wait(NextCheck)
        case due(Pending)
    }

    private let store: WallpaperAutomationStore
    private let catalog: any WallpaperCatalog
    private let desktop: DesktopWallpaperApplier
    private let now: () -> Date
    private let resolve: @MainActor (UUID) -> DisplayTarget?
    private let currentImage: @MainActor (DisplayTarget) -> URL?
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "daily")
    private var inFlight = false

    init(
        store: WallpaperAutomationStore,
        catalog: any WallpaperCatalog,
        desktop: DesktopWallpaperApplier,
        now: @escaping () -> Date = Date.init,
        resolve: @escaping @MainActor (UUID) -> DisplayTarget? = { DisplayTarget.resolve(persistentID: $0) },
        currentImage: @escaping @MainActor (DisplayTarget) -> URL? = { target in
            target.resolve().flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        }
    ) {
        self.store = store
        self.catalog = catalog
        self.desktop = desktop
        self.now = now
        self.resolve = resolve
        self.currentImage = currentImage
    }

    func check() async -> NextCheck {
        guard !inFlight else { return .retry }
        inFlight = true
        defer { inFlight = false }

        do {
            switch try readiness() {
            case .wait(let delay):
                return delay
            case .due(let pending):
                return try await update(pending)
            }
        } catch is CancellationError {
            return .stop
        } catch {
            logger.error("Automatic wallpaper was stopped because its state is unavailable.")
            return .stop
        }
    }

    static func nextDay(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.dateInterval(of: .day, for: date)?.end ?? date.addingTimeInterval(900)
    }

    private var today: String { WallpaperDate.inChina(containing: now()).isoDate }

    private func readiness() throws -> Readiness {
        try store.withLock { transaction in
            var state = try transaction.read()
            guard state.mode == .daily, let display = state.displayUUID else { return .wait(.stop) }
            let day = today
            if (state.lastAppliedDate ?? "") >= day {
                try setFeedback(.applied, in: &state, transaction: transaction)
                return .wait(.nextDay)
            }
            guard let target = resolve(display) else {
                try setFeedback(.displayUnavailable, in: &state, transaction: transaction)
                return .wait(.retry)
            }
            if let attempt = state.currentAttempt, attempt.date >= day {
                if attempt.date == day {
                    try reconcile(attempt, target: target, state: &state, transaction: transaction)
                }
                return .wait(.nextDay)
            }
            return .due(Pending(day: day, generation: state.generation, display: display, target: target))
        }
    }

    private func update(_ pending: Pending) async throws -> NextCheck {
        let wallpaper: Wallpaper?
        do {
            let page = try await catalog.latest()
            wallpaper = page.wallpapers.first { $0.id.date.isoDate == pending.day }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return try record(.failed, for: pending)
        }

        guard let wallpaper else { return try record(.waiting, for: pending) }
        let skip = try store.withLock { try skipReason($0.read(), pending) }
        if let skip { return skip }

        var delay: NextCheck = .retry
        do {
            try await desktop.apply(wallpaper, target: pending.target) { file, install in
                delay = try self.commit(wallpaper, from: file, pending: pending, install: install)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as WallpaperAutomationStoreError {
            throw error
        } catch {
            return try record(.failed, for: pending)
        }
        return delay
    }

    private func commit(
        _ wallpaper: Wallpaper, from file: URL, pending: Pending, install: () throws -> Void
    ) throws -> NextCheck {
        try store.withLock { transaction in
            try Task.checkCancellation()
            var state = try transaction.read()
            if let skip = skipReason(state, pending) { return skip }
            guard resolve(pending.display) == pending.target else {
                try setFeedback(.displayUnavailable, in: &state, transaction: transaction)
                return .retry
            }

            state.currentAttempt = WallpaperAutomationAttempt(
                date: pending.day, imageID: wallpaper.imageID, displayUUID: pending.display
            )
            try transaction.write(state)
            do {
                try install()
            } catch {
                if currentImage(pending.target)?.standardizedFileURL != file.standardizedFileURL {
                    state.currentAttempt = nil
                    state.feedback = (error as? DesktopWallpaperError) == .displayUnavailable ? .displayUnavailable : .failed
                    try transaction.write(state)
                    return .retry
                }
            }
            try rememberSuccess(pending.day, display: pending.display, in: &state, transaction: transaction)
            return .nextDay
        }
    }

    private func reconcile(
        _ attempt: WallpaperAutomationAttempt, target: DisplayTarget, state: inout WallpaperAutomationState,
        transaction: WallpaperAutomationStore.Transaction
    ) throws {
        if attempt.displayUUID == state.displayUUID,
           let expected = try? desktop.persistentURL(for: attempt.imageID),
           currentImage(target)?.standardizedFileURL == expected.standardizedFileURL {
            try rememberSuccess(attempt.date, display: attempt.displayUUID, in: &state, transaction: transaction)
        } else if attempt.phase != .uncertain || state.feedback != .uncertain {
            state.currentAttempt?.phase = .uncertain
            state.feedback = .uncertain
            try transaction.write(state)
        }
    }

    private func record(_ feedback: WallpaperAutomationFeedback, for pending: Pending) throws -> NextCheck {
        try store.withLock { transaction in
            var state = try transaction.read()
            if let skip = skipReason(state, pending) { return skip }
            try setFeedback(feedback, in: &state, transaction: transaction)
            return .retry
        }
    }

    private func skipReason(_ state: WallpaperAutomationState, _ pending: Pending) -> NextCheck? {
        guard state.mode == .daily else { return .stop }
        let day = today
        if (state.lastAppliedDate ?? "") >= day || (state.currentAttempt?.date ?? "") >= day {
            return .nextDay
        }
        if state.generation != pending.generation || state.displayUUID != pending.display || day != pending.day {
            return .retry
        }
        return nil
    }

    private func rememberSuccess(
        _ day: String, display: UUID, in state: inout WallpaperAutomationState,
        transaction: WallpaperAutomationStore.Transaction
    ) throws {
        state.lastAppliedDate = day
        state.lastAppliedDisplayUUID = display
        state.currentAttempt = nil
        state.feedback = .applied
        try transaction.write(state)
    }

    private func setFeedback(
        _ feedback: WallpaperAutomationFeedback, in state: inout WallpaperAutomationState,
        transaction: WallpaperAutomationStore.Transaction
    ) throws {
        guard state.feedback != feedback else { return }
        state.feedback = feedback
        try transaction.write(state)
    }
}
