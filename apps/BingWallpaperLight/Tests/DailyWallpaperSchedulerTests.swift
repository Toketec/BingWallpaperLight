import AppKit
import XCTest
@testable import BingWallpaperLight

final class DailyWallpaperSchedulerTests: XCTestCase {
    @MainActor
    func testBeijingDateDoesNotRepeatAndNextDayCanApply() async throws {
        let fixture = try SchedulerFixture()
        defer { fixture.files.remove() }
        let second = Wallpaper(
            id: WallpaperID(date: WallpaperDate(bingDate: "20261130")!),
            imageID: "OHR.DailyFixture_ZH-CN1", title: nil, copyright: nil
        )
        try fixture.enable()
        let before = fixture.clock.date
        XCTAssertEqual(DailyWallpaperScheduler.nextDay(after: before).timeIntervalSince(before), 1)
        let first = await fixture.scheduler.check()
        _ = try fixture.files.store.choose(.daily, display: fixture.alternateDisplay)
        let repeated = await fixture.scheduler.check()
        XCTAssertEqual(first, .nextDay)
        XCTAssertEqual(repeated, .nextDay)
        XCTAssertEqual(try fixture.files.store.read().lastAppliedDisplayUUID, fixture.display)
        XCTAssertEqual(fixture.installedTargets, [fixture.target])

        fixture.clock.date.addTimeInterval(1)
        await fixture.catalog.offer([second, SystemWallpaperFixture.current])
        let next = await fixture.scheduler.check()
        XCTAssertEqual(next, .nextDay)
        XCTAssertEqual(try fixture.files.store.read().lastAppliedDate, "2026-11-30")
        XCTAssertEqual(try fixture.files.store.read().lastAppliedDisplayUUID, fixture.alternateDisplay)
        XCTAssertEqual(fixture.installedTargets, [fixture.target, fixture.alternateTarget])
        XCTAssertEqual(fixture.installed.map(\.lastPathComponent), [
            SystemWallpaperFixture.current.imageID + ".jpg", second.imageID + ".jpg"
        ])
    }

    @MainActor
    func testManualModeDoesNotRequestCatalogOrOriginal() async throws {
        let fixture = try SchedulerFixture()
        defer { fixture.files.remove() }

        let next = await fixture.scheduler.check()
        XCTAssertEqual(next, .stop)
        XCTAssertTrue(fixture.installed.isEmpty)
        let catalogRequests = await fixture.catalog.requests
        let imageRequests = await fixture.images.requests
        XCTAssertEqual(catalogRequests, 0)
        XCTAssertTrue(imageRequests.isEmpty)
    }

    @MainActor
    func testOlderFeedAndDisconnectedDisplayWaitForRecovery() async throws {
        let fixture = try SchedulerFixture()
        defer { fixture.files.remove() }
        try fixture.enable()
        fixture.displayConnected = false
        let disconnected = await fixture.scheduler.check()
        XCTAssertEqual(disconnected, .retry)
        XCTAssertEqual(try fixture.files.store.read().feedback, .displayUnavailable)

        fixture.displayConnected = true
        await fixture.catalog.offer([SystemWallpaperFixture.history])
        let unpublished = await fixture.scheduler.check()
        XCTAssertEqual(unpublished, .retry)
        XCTAssertEqual(try fixture.files.store.read().feedback, .waiting)
        let prematureRequests = await fixture.images.requests
        XCTAssertTrue(prematureRequests.isEmpty)

        await fixture.catalog.offer([SystemWallpaperFixture.current])
        let recovered = await fixture.scheduler.check()
        XCTAssertEqual(recovered, .nextDay)
        XCTAssertEqual(fixture.installed.count, 1)
        XCTAssertEqual(try fixture.files.store.read().feedback, .applied)
    }

    @MainActor
    func testSwitchingToManualDuringUHDPreparationBlocksSystemMutation() async throws {
        let gate = TestGate()
        let fixture = try SchedulerFixture(beforeImage: { await gate.wait() })
        defer { fixture.files.remove() }
        try fixture.enable()
        let attempt = Task { await fixture.scheduler.check() }
        await gate.waitUntilEntered()

        _ = try WallpaperAutomationStore(directory: fixture.files.directory).choose(.manual)
        await gate.open()
        let result = await attempt.value

        XCTAssertEqual(result, .stop)
        XCTAssertEqual(try fixture.files.store.read().mode, .manual)
        XCTAssertNil(try fixture.files.store.read().lastAppliedDate)
        XCTAssertTrue(fixture.installed.isEmpty)
    }

    @MainActor
    func testDisconnectAfterOriginalDownloadedDoesNotFallBackToAnotherDisplay() async throws {
        let gate = TestGate()
        let fixture = try SchedulerFixture(beforeImage: { await gate.wait() })
        defer { fixture.files.remove() }
        try fixture.enable()
        let attempt = Task { await fixture.scheduler.check() }
        await gate.waitUntilEntered()

        fixture.displayConnected = false
        await gate.open()
        let result = await attempt.value

        XCTAssertEqual(result, .retry)
        XCTAssertTrue(fixture.installed.isEmpty)
        XCTAssertEqual(try fixture.files.store.read().feedback, .displayUnavailable)
    }

    @MainActor
    func testRetargetingDuringPreparationFencesTheOldDisplay() async throws {
        let gate = TestGate()
        let fixture = try SchedulerFixture(beforeImage: { await gate.wait() })
        defer { fixture.files.remove() }
        try fixture.enable()
        let attempt = Task { await fixture.scheduler.check() }
        await gate.waitUntilEntered()

        _ = try fixture.files.store.choose(.daily, display: fixture.alternateDisplay)
        await gate.open()
        let stale = await attempt.value
        XCTAssertEqual(stale, .retry)
        XCTAssertTrue(fixture.installedTargets.isEmpty)

        let rebound = await fixture.scheduler.check()
        XCTAssertEqual(rebound, .nextDay)
        XCTAssertEqual(fixture.installedTargets, [fixture.alternateTarget])
    }

    @MainActor
    func testSystemFailureReleasesAttemptAndRetries() async throws {
        let fixture = try SchedulerFixture()
        defer { fixture.files.remove() }
        try fixture.enable()
        fixture.rejectSystemCall = true

        let failed = await fixture.scheduler.check()
        XCTAssertEqual(failed, .retry)
        XCTAssertNil(try fixture.files.store.read().currentAttempt)
        XCTAssertEqual(try fixture.files.store.read().feedback, .failed)
        fixture.rejectSystemCall = false
        let recovered = await fixture.scheduler.check()
        XCTAssertEqual(recovered, .nextDay)
        XCTAssertEqual(fixture.installed.count, 1)
    }

    @MainActor
    func testInterruptedApplicationReconcilesOrWaitsWithoutReplaying() async throws {
        let fixture = try SchedulerFixture()
        defer { fixture.files.remove() }
        try fixture.enable()
        let wallpaper = SystemWallpaperFixture.current
        try fixture.files.store.withLock { transaction in
            var state = try transaction.read()
            state.currentAttempt = WallpaperAutomationAttempt(
                date: wallpaper.id.date.isoDate, imageID: wallpaper.imageID, displayUUID: fixture.display
            )
            try transaction.write(state)
        }

        let unresolved = await fixture.scheduler.check()
        XCTAssertEqual(unresolved, .nextDay)
        XCTAssertEqual(try fixture.files.store.read().currentAttempt?.phase, .uncertain)
        XCTAssertTrue(fixture.installed.isEmpty)

        fixture.observedImage = try fixture.desktop.persistentURL(for: wallpaper.imageID)
        let reconciled = await fixture.scheduler.check()
        XCTAssertEqual(reconciled, .nextDay)
        XCTAssertNil(try fixture.files.store.read().currentAttempt)
        XCTAssertEqual(try fixture.files.store.read().lastAppliedDate, wallpaper.id.date.isoDate)
        XCTAssertEqual(try fixture.files.store.read().lastAppliedDisplayUUID, fixture.display)
        XCTAssertTrue(fixture.installed.isEmpty)
    }
}

private actor SchedulerCatalog: WallpaperCatalog {
    private var wallpapers = [SystemWallpaperFixture.current]
    private(set) var requests = 0

    func offer(_ wallpapers: [Wallpaper]) { self.wallpapers = wallpapers }

    func latest() async throws -> CatalogPage {
        requests += 1
        return CatalogPage(wallpapers: wallpapers, status: .fresh, missingDates: [], issues: [])
    }

    func history(year: Int, month: Int) async throws -> CatalogPage { try await latest() }
}

@MainActor
private final class SchedulerClock {
    var date = ISO8601DateFormatter().date(from: "2026-11-29T15:59:59Z")!
}

@MainActor
private final class SchedulerFixture {
    let files: AutomationStoreFixture
    let images: SystemImageFixture
    let catalog = SchedulerCatalog()
    let clock = SchedulerClock()
    let display = UUID()
    let alternateDisplay = UUID()
    lazy var target = DisplayTarget(displayID: 53, persistentID: display)
    lazy var alternateTarget = DisplayTarget(displayID: 54, persistentID: alternateDisplay)
    var displayConnected = true
    var rejectSystemCall = false
    var observedImage: URL?
    var installed: [URL] = []
    var installedTargets: [DisplayTarget] = []
    lazy var desktop = DesktopWallpaperApplier(
        images: images, directory: files.directory.appendingPathComponent("Applied")
    ) { [unowned self] file, target, _ in
        if self.rejectSystemCall { throw DesktopWallpaperError.systemRejected }
        self.installed.append(file)
        self.installedTargets.append(target)
        self.observedImage = file
    }
    lazy var scheduler = DailyWallpaperScheduler(
        store: files.store, catalog: catalog, desktop: desktop,
        now: { [unowned self] in self.clock.date },
        resolve: { [unowned self] display in
            guard self.displayConnected else { return nil }
            if display == self.display { return self.target }
            if display == self.alternateDisplay { return self.alternateTarget }
            return nil
        },
        currentImage: { [unowned self] _ in self.observedImage }
    )

    init(beforeImage: @escaping @Sendable () async -> Void = {}) throws {
        files = try AutomationStoreFixture()
        images = SystemImageFixture(file: try SystemWallpaperFixture.makeJPEG(in: files.directory)) { _ in
            await beforeImage()
        }
    }

    func enable() throws { _ = try files.store.choose(.daily, display: display) }
}
