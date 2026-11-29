import XCTest
@testable import BingWallpaperLight

final class DailyWallpaperControlsTests: XCTestCase {
    @MainActor
    func testSelectionAndScreenArePersistedBeforeEnablingTheAgent() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let display = UUID()
        let service = RegistrationFixture()
        service.onRun = {
            XCTAssertEqual(try fixture.store.read().backgroundUpdateRequested, true)
            XCTAssertEqual(try fixture.store.read().mode, .daily)
            XCTAssertEqual(try fixture.store.read().displayUUID, display)
            try fixture.store.report(.enabled)
        }
        let controller = DailyWallpaperModeController(store: fixture.store, registration: service)

        await controller.select(.daily, display: display)

        XCTAssertEqual(controller.state.mode, .daily)
        XCTAssertEqual(controller.status, .enabled)
    }

    @MainActor
    func testOneSelectionPreparesTheDirectoryAndEnablesTheAgent() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let directory = fixture.directory.appendingPathComponent("Automation")
        let store = WallpaperAutomationStore(directory: directory)
        let service = RegistrationFixture()
        let display = UUID()
        service.onRun = {
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            } else {
                XCTAssertEqual(try store.read().mode, .daily)
                XCTAssertEqual(try store.read().displayUUID, display)
                try store.report(.enabled)
            }
        }
        let controller = DailyWallpaperModeController(store: store, registration: service)

        await controller.select(.daily, display: display)

        XCTAssertEqual(controller.state.mode, .daily)
        XCTAssertEqual(controller.status, .enabled)
        XCTAssertEqual(service.invocations, 2)
    }

    @MainActor
    func testClickingAlreadySelectedDailyModeRechecksSystemPermission() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let service = RegistrationFixture()
        service.onRun = { try fixture.store.report(.requiresApproval) }
        let controller = DailyWallpaperModeController(store: fixture.store, registration: service)
        let display = UUID()

        await controller.select(.daily, display: display)
        await controller.select(.daily, display: display)

        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.message?.contains("系统设置") == true)
        XCTAssertEqual(service.invocations, 2)
        controller.openSettings()
        XCTAssertEqual(service.settingsOpened, 1)

        service.onRun = { try fixture.store.report(.enabled) }
        await controller.select(.daily, display: UUID())
        XCTAssertEqual(controller.status, .enabled)
        XCTAssertEqual(controller.state.displayUUID, display)
    }

    @MainActor
    func testManualFenceIsPersistedBeforeUnregisterEvenIfSystemRejectsIt() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        _ = try fixture.store.choose(.daily, display: UUID())
        let service = RegistrationFixture()
        service.onRun = {
            XCTAssertEqual(try fixture.store.read().backgroundUpdateRequested, true)
            XCTAssertEqual(try fixture.store.read().mode, .manual)
            throw CocoaError(.featureUnsupported)
        }
        let controller = DailyWallpaperModeController(store: fixture.store, registration: service)

        await controller.select(.manual, display: nil)

        XCTAssertEqual(controller.state.mode, .manual)
        XCTAssertEqual(try fixture.store.read().mode, .manual)
        XCTAssertNotNil(controller.errorMessage)
    }

    @MainActor
    func testMissingDisplayDoesNotPrepareOrEnableAgent() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let service = RegistrationFixture()
        let controller = DailyWallpaperModeController(store: fixture.store, registration: service)

        await controller.select(.daily, display: nil)

        XCTAssertEqual(try fixture.store.read().mode, .manual)
        XCTAssertEqual(service.invocations, 0)
    }
}

@MainActor
private final class RegistrationFixture: WallpaperBackgroundRegistration {
    var onRun: () throws -> Void = {}
    private(set) var invocations = 0
    private(set) var settingsOpened = 0

    func run() async throws {
        invocations += 1
        try onRun()
    }

    func openSettings() { settingsOpened += 1 }
}
