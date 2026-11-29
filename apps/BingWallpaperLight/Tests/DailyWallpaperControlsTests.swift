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
        let controller = DailyWallpaperModeController(access: AccessFixture(store: fixture.store), registration: service)

        await controller.select(.daily, display: display)

        XCTAssertEqual(controller.state.mode, .daily)
        XCTAssertEqual(controller.status, .enabled)
    }

    @MainActor
    func testPermissionIsRequestedAgainAfterCancellingFolderSelection() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let service = RegistrationFixture()
        let access = AccessFixture(store: fixture.store)
        access.canAccess = false
        let controller = DailyWallpaperModeController(access: access, registration: service)
        let display = UUID()

        await controller.select(.daily, display: display)
        await controller.select(.daily, display: display)

        XCTAssertEqual(controller.state.mode, .manual)
        XCTAssertTrue(controller.message?.contains("授权") == true)
        XCTAssertEqual(access.prompts, 2)
        XCTAssertEqual(service.invocations, 2)
    }

    @MainActor
    func testClickingAlreadySelectedDailyModeRechecksSystemPermission() async throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let service = RegistrationFixture()
        service.onRun = { try fixture.store.report(.requiresApproval) }
        let controller = DailyWallpaperModeController(access: AccessFixture(store: fixture.store), registration: service)
        let display = UUID()

        await controller.select(.daily, display: display)
        await controller.select(.daily, display: display)

        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertTrue(controller.message?.contains("系统设置") == true)
        XCTAssertEqual(service.invocations, 2)
        controller.openSettings()
        XCTAssertEqual(service.settingsOpened, 1)

        service.onRun = { try fixture.store.report(.enabled) }
        await controller.select(.daily, display: display)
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
        let controller = DailyWallpaperModeController(access: AccessFixture(store: fixture.store), registration: service)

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
        let controller = DailyWallpaperModeController(access: AccessFixture(store: fixture.store), registration: service)

        await controller.select(.daily, display: nil)

        XCTAssertEqual(try fixture.store.read().mode, .manual)
        XCTAssertEqual(service.invocations, 0)
    }
}

@MainActor
private final class AccessFixture: WallpaperAutomationAccess {
    let store: WallpaperAutomationStore
    var canAccess = true
    private(set) var prompts = 0

    init(store: WallpaperAutomationStore) { self.store = store }

    func withStore<Result>(
        allowChoosing: Bool, _ operation: (WallpaperAutomationStore) async throws -> Result
    ) async throws -> Result {
        guard canAccess else {
            if allowChoosing {
                prompts += 1
                throw CancellationError()
            }
            throw ArchiveFolderError.folderUnavailable
        }
        return try await operation(store)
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
