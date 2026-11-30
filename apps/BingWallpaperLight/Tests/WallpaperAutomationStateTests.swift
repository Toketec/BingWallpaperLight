import Darwin
import Foundation
import XCTest
@testable import BingWallpaperLight

final class WallpaperAutomationStateTests: XCTestCase {
    func testAutomationDirectoryUsesTheAccountHomeOutsideTheAppContainer() throws {
        let account = try XCTUnwrap(getpwuid(getuid()))
        let home = String(cString: account.pointee.pw_dir)
        XCTAssertEqual(WallpaperAutomationStore.userDirectory.path,
                       home + "/Library/Application Support/BingWallpaperLight/Automation")
    }

    func testDefaultsToManualAndPersistsModeDisplayAndGeneration() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        XCTAssertEqual(try fixture.store.read(), .initial)
        let display = UUID()
        let enabled = try fixture.store.choose(.daily, display: display)
        XCTAssertEqual(enabled.mode, .daily)
        XCTAssertEqual(enabled.displayUUID, display)
        XCTAssertNotEqual(enabled.generation, WallpaperAutomationState.initial.generation)

        let reopened = WallpaperAutomationStore(directory: fixture.directory)
        XCTAssertEqual(try reopened.read(), enabled)
        XCTAssertEqual(try reopened.choose(.daily, display: display).generation, enabled.generation)
        let disabled = try reopened.choose(.manual)
        XCTAssertEqual(disabled.mode, .manual)
        XCTAssertNil(disabled.displayUUID)
        XCTAssertNotEqual(disabled.generation, enabled.generation)
    }

    func testDisablingKeepsDailyCompletionAndInFlightRecoveryRecord() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let display = UUID()
        _ = try fixture.store.choose(.daily, display: display)
        let attempt = WallpaperAutomationAttempt(date: "2026-11-29", imageID: "test", displayUUID: display)

        try fixture.store.withLock {
            var state = try $0.read()
            state.lastAppliedDate = "2026-11-28"
            state.currentAttempt = attempt
            try $0.write(state)
        }

        let disabled = try fixture.store.choose(.manual)
        XCTAssertEqual(disabled.lastAppliedDate, "2026-11-28")
        XCTAssertEqual(disabled.currentAttempt, attempt)
    }

    func testUnknownVersionFailsClosedWithoutReplacingData() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let bytes = Data(#"{"schemaVersion":2,"mode":"daily"}"#.utf8)
        let file = fixture.directory.appendingPathComponent("wallpaper-automation-v1.json")
        try bytes.write(to: file)

        XCTAssertThrowsError(try fixture.store.choose(.daily, display: UUID())) {
            XCTAssertEqual($0 as? WallpaperAutomationStoreError, .unsupportedVersion)
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testLegacyDailyRecordKeepsCompletionDateWithoutGuessingItsDisplay() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let original = UUID()
        let legacy = """
        {"schemaVersion":1,"mode":"daily","generation":"\(UUID())","displayUUID":"\(original)","lastAppliedDate":"2026-11-29"}
        """
        try Data(legacy.utf8).write(to: fixture.directory.appendingPathComponent("wallpaper-automation-v1.json"))

        XCTAssertEqual(try fixture.store.read().displayUUID, original)
        let rebound = try fixture.store.choose(.daily, display: UUID())
        XCTAssertEqual(rebound.lastAppliedDate, "2026-11-29")
        XCTAssertNil(rebound.lastAppliedDisplayUUID)
    }

    func testSeparateStoreInstancesSerializeReadModifyWrite() throws {
        let fixture = try AutomationStoreFixture()
        defer { fixture.remove() }
        let firstHeld = expectation(description: "First file lock acquired")
        let secondComplete = expectation(description: "Second reader completed")
        let release = DispatchSemaphore(value: 0)
        let display = UUID()
        let store = fixture.store
        let directory = fixture.directory
        DispatchQueue.global().async {
            do {
                try store.withLock { transaction in
                    firstHeld.fulfill()
                    guard release.wait(timeout: .now() + 3) == .success else {
                        XCTFail("Timed out waiting to release first lock")
                        return
                    }
                    var state = try transaction.read()
                    state.mode = .daily
                    state.displayUUID = display
                    try transaction.write(state)
                }
            } catch { XCTFail(error.localizedDescription) }
        }
        wait(for: [firstHeld], timeout: 3)
        DispatchQueue.global().async {
            do {
                let second = WallpaperAutomationStore(directory: directory)
                XCTAssertEqual(try second.read().displayUUID, display)
                _ = try second.choose(.manual)
            } catch { XCTFail(error.localizedDescription) }
            secondComplete.fulfill()
        }
        release.signal()
        wait(for: [secondComplete], timeout: 3)
        XCTAssertEqual(try store.read().mode, .manual)
    }
}

struct AutomationStoreFixture {
    let directory: URL
    let store: WallpaperAutomationStore

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = WallpaperAutomationStore(directory: directory)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
