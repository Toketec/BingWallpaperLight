import XCTest
@testable import BingWallpaperLight

final class DailyWallpaperControlsTests: XCTestCase {
    @MainActor
    func testSelectionIsPersistedBeforeRegisterAndWaitsForApproval() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let display = UUID()
        let service = RegistrationFixture()
        service.onRegister = {
            XCTAssertEqual(try fixture.store.read().mode, .daily)
            XCTAssertEqual(try fixture.store.read().displayUUID, display)
        }
        let controller = DailyWallpaperModeController(store: fixture.store, registration: service)
        XCTAssertEqual(controller.state.mode, .manual)

        controller.select(.daily, display: display)

        XCTAssertEqual(controller.state.mode, .daily)
        XCTAssertEqual(controller.status, .requiresApproval)
        XCTAssertEqual(controller.message, "等待 macOS 允许后台运行。")
        controller.openSettings()
        XCTAssertEqual(service.settingsOpened, 1)
    }

    @MainActor
    func testManualFenceIsPersistedBeforeUnregisterEvenIfSystemRejectsIt() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        _ = try fixture.store.choose(.daily, display: UUID())
        let service = RegistrationFixture()
        service.status = .enabled
        service.onUnregister = {
            XCTAssertEqual(try fixture.store.read().mode, .manual)
            throw CocoaError(.featureUnsupported)
        }
        let controller = DailyWallpaperModeController(store: fixture.store, registration: service)

        controller.select(.manual, display: nil)

        XCTAssertEqual(controller.state.mode, .manual)
        XCTAssertEqual(try fixture.store.read().mode, .manual)
        XCTAssertNotNil(controller.errorMessage)
    }

    @MainActor
    func testAccessDeniedDoesNotLookLikeARegistrationFailure() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let denied = WallpaperAutomationStore(directory: fixture.directory.appendingPathComponent("missing"))
        let service = RegistrationFixture()
        let controller = DailyWallpaperModeController(store: denied, registration: service)

        controller.select(.daily, display: UUID())

        XCTAssertEqual(controller.state.mode, .manual)
        XCTAssertEqual(controller.errorMessage, WallpaperAutomationStoreError.unavailable.localizedDescription)
        XCTAssertEqual(service.registrations, 0)
    }

    @MainActor
    func testUnavailableSharedContainerAndDisplayDoNotRegister() throws {
        let service = RegistrationFixture()
        let unavailable = DailyWallpaperModeController(store: nil, registration: service)
        unavailable.select(.daily, display: UUID())
        XCTAssertEqual(unavailable.state.mode, .manual)
        XCTAssertNotNil(unavailable.errorMessage)

        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let noDisplay = DailyWallpaperModeController(store: fixture.store, registration: service)
        noDisplay.select(.daily, display: nil)
        XCTAssertEqual(try fixture.store.read().mode, .manual)
        XCTAssertEqual(service.registrations, 0)
    }
}

@MainActor
private final class RegistrationFixture: WallpaperBackgroundRegistration {
    var status: WallpaperBackgroundStatus = .notRegistered
    var onRegister: () throws -> Void = {}
    var onUnregister: () throws -> Void = {}
    private(set) var registrations = 0
    private(set) var settingsOpened = 0

    func register() throws {
        try onRegister()
        registrations += 1
        status = .requiresApproval
    }

    func unregister() throws {
        try onUnregister()
        status = .notRegistered
    }

    func openSettings() { settingsOpened += 1 }
}
