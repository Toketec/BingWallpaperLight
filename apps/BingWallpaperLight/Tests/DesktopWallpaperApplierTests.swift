import AppKit
import XCTest
@testable import BingWallpaperLight

final class DesktopWallpaperApplierTests: XCTestCase {
    @MainActor
    func testApplicationUsesCapturedDisplayFillOptionsAndPersistentFile() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let sourceBytes = try Data(contentsOf: source)
        let directory = fixture.root.appendingPathComponent("Application Support/Applied", isDirectory: true)
        let images = SystemImageFixture(file: source)
        let target = DisplayTarget(displayID: 31, persistentID: UUID())
        var appliedFile: URL?
        let applier = DesktopWallpaperApplier(images: images, directory: directory) { file, display, options in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(display, target)
            XCTAssertEqual((options[.imageScaling] as? NSNumber)?.uintValue, NSImageScaling.scaleProportionallyUpOrDown.rawValue)
            XCTAssertEqual(options[.allowClipping] as? Bool, true)
            appliedFile = file
        }

        try await applier.apply(SystemWallpaperFixture.current, target: target)
        let first = try XCTUnwrap(appliedFile)
        XCTAssertEqual(first.deletingLastPathComponent().path, directory.path)
        XCTAssertNotEqual(first, source)
        XCTAssertEqual(try Data(contentsOf: first), sourceBytes)
        let requests = await images.requests
        XCTAssertEqual(requests, [.uhd])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), [])

        try FileManager.default.removeItem(at: source)
        let offline = SystemImageFixture(file: source) { _ in throw WallpaperImageError.transport }
        let restarted = DesktopWallpaperApplier(images: offline, directory: directory) { file, _, _ in appliedFile = file }
        try await restarted.apply(SystemWallpaperFixture.current, target: target)
        XCTAssertEqual(appliedFile, first)
        XCTAssertEqual(try Data(contentsOf: first), sourceBytes)
        let offlineRequests = await offline.requests
        XCTAssertTrue(offlineRequests.isEmpty)
    }

    @MainActor
    func testUnavailableTargetSurfacesErrorWithoutFallingBackToAnotherDisplay() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let missing = DisplayTarget(displayID: .max, persistentID: UUID())
        XCTAssertNil(missing.resolve())
        let directory = fixture.root.appendingPathComponent("Applied", isDirectory: true)
        let applier = DesktopWallpaperApplier(images: SystemImageFixture(file: source), directory: directory)

        do {
            try await applier.apply(SystemWallpaperFixture.current, target: missing)
            XCTFail("Expected unavailable display.")
        } catch DesktopWallpaperError.displayUnavailable {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
        }
    }

    @MainActor
    func testDisconnectWhilePreparingKeepsOriginalDisplayIdentity() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let gate = TestGate()
        let images = SystemImageFixture(file: source) { _ in await gate.wait() }
        let directory = fixture.root.appendingPathComponent("Applied", isDirectory: true)
        let target = DisplayTarget(displayID: 42, persistentID: UUID())
        var available = true
        var attempted: [DisplayTarget] = []
        let applier = DesktopWallpaperApplier(images: images, directory: directory) { _, display, _ in
            attempted.append(display)
            guard available else { throw DesktopWallpaperError.displayUnavailable }
        }

        let request = Task { try await applier.apply(SystemWallpaperFixture.history, target: target) }
        await gate.waitUntilEntered()
        available = false
        await gate.open()
        do {
            try await request.value
            XCTFail("Expected disconnect to fail.")
        } catch DesktopWallpaperError.displayUnavailable {
            XCTAssertEqual(attempted, [target])
        }
    }

    @MainActor
    func testSameDisplayUsesClickOrderAndOtherDisplayCanProceed() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let gate = TestGate()
        let current = SystemWallpaperFixture.current
        let history = SystemWallpaperFixture.history
        let images = SystemImageFixture(file: source) { wallpaper in
            if wallpaper.id == current.id { await gate.wait() }
        }
        let directory = fixture.root.appendingPathComponent("Applied", isDirectory: true)
        let mainDisplay = DisplayTarget(displayID: 11, persistentID: UUID())
        let reconnected = DisplayTarget(displayID: 13, persistentID: mainDisplay.persistentID)
        let otherDisplay = DisplayTarget(displayID: 12, persistentID: UUID())
        var applied: [(DisplayTarget, String)] = []
        let applier = DesktopWallpaperApplier(images: images, directory: directory) { file, target, _ in
            applied.append((target, file.deletingPathExtension().lastPathComponent))
        }

        let first = Task { try await applier.apply(current, target: mainDisplay) }
        await gate.waitUntilEntered()
        let second = Task { try await applier.apply(history, target: reconnected) }
        defer {
            first.cancel()
            second.cancel()
        }
        try await applier.apply(history, target: otherDisplay)
        let beforeRelease = applied.map(\.0)
        await gate.open()
        try await first.value
        try await second.value

        XCTAssertEqual(beforeRelease, [otherDisplay])
        XCTAssertEqual(applied.map(\.0), [otherDisplay, mainDisplay, reconnected])
        XCTAssertEqual(applied.map(\.1), [history.imageID, current.imageID, history.imageID])
    }

    @MainActor
    func testSystemErrorCanRetryUsingPreparedFile() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let images = SystemImageFixture(file: source)
        let directory = fixture.root.appendingPathComponent("Applied", isDirectory: true)
        let target = DisplayTarget(displayID: 17, persistentID: UUID())
        var called = 0
        let applier = DesktopWallpaperApplier(images: images, directory: directory) { _, _, _ in
            called += 1
            if called == 1 { throw CocoaError(.featureUnsupported) }
        }

        do {
            try await applier.apply(SystemWallpaperFixture.current, target: target)
            XCTFail("Expected macOS rejection.")
        } catch DesktopWallpaperError.systemRejected {
            XCTAssertEqual(called, 1)
        }
        try await applier.apply(SystemWallpaperFixture.current, target: target)
        let requests = await images.requests
        XCTAssertEqual(called, 2)
        XCTAssertEqual(requests, [.uhd])
    }
}
