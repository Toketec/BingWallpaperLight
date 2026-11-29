import Foundation
import XCTest
@testable import BingWallpaperLight

final class ArchiveFolderAccessTests: XCTestCase {
    @MainActor
    func testSignedHostCanRoundTripSecurityScopedBookmark() throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let bookmarks = SecurityScopedArchiveBookmarks()

        let data = try bookmarks.create(for: fixture.folder)
        let resolved = try bookmarks.resolve(data)
        XCTAssertEqual(resolved.folder.resolvingSymlinksInPath().path, fixture.folder.resolvingSymlinksInPath().path)
        XCTAssertFalse(resolved.isStale)
        XCTAssertTrue(bookmarks.startAccessing(resolved.folder))
        bookmarks.stopAccessing(resolved.folder)
    }

    @MainActor
    func testFirstSelectionPersistsAndLaterInstanceUsesStoredFolder() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        var pickerCount = 0
        let first = fixture.access {
            pickerCount += 1
            return fixture.folder
        }

        let selected = try await first.withFolder { folder in
            XCTAssertGreaterThan(fixture.bookmarks.activeCount, 0)
            return folder
        }
        XCTAssertEqual(selected, fixture.folder)
        XCTAssertEqual(pickerCount, 1)
        let stored = try XCTUnwrap(fixture.defaults.data(forKey: ArchiveFolderAccess.bookmarkKey))
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
        XCTAssertEqual(fixture.bookmarks.implicitStops, 1)

        let restarted = fixture.access {
            XCTFail("A valid bookmark should avoid the picker.")
            return nil
        }
        let restored = try await restarted.withFolder { $0 }
        XCTAssertEqual(restored, fixture.folder)
        XCTAssertEqual(fixture.defaults.data(forKey: ArchiveFolderAccess.bookmarkKey), stored)
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testStaleBookmarkIsRefreshedWhileScopeIsOpen() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let stale = fixture.authorize(fixture.folder, stale: true)
        let access = fixture.access {
            XCTFail("A resolvable stale bookmark should be refreshed in place.")
            return nil
        }

        let resolved = try await access.withFolder { $0 }

        XCTAssertEqual(resolved, fixture.folder)
        XCTAssertNotEqual(fixture.defaults.data(forKey: ArchiveFolderAccess.bookmarkKey), stale)
        XCTAssertTrue(fixture.bookmarks.createdDuringExplicitAccess)
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testRevokedBookmarkOffersAnotherFolder() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let unavailable = fixture.root.appendingPathComponent("Previously authorized", isDirectory: true)
        try FileManager.default.createDirectory(at: unavailable, withIntermediateDirectories: false)
        let stale = fixture.authorize(unavailable)
        fixture.bookmarks.denied.insert(unavailable)

        let selected = try await fixture.access { fixture.folder }.withFolder { $0 }

        XCTAssertEqual(selected, fixture.folder)
        XCTAssertNotEqual(fixture.defaults.data(forKey: ArchiveFolderAccess.bookmarkKey), stale)
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testCancellationDoesNotReplaceBookmarkOrStartFileTransaction() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let missing = fixture.root.appendingPathComponent("Missing", isDirectory: true)
        let existingData = fixture.authorize(missing)
        let access = fixture.access { nil }

        do {
            _ = try await access.withFolder { _ in
                XCTFail("A cancelled picker should not start a transaction.")
            }
            XCTFail("Expected cancellation.")
        } catch is CancellationError {
            XCTAssertEqual(fixture.defaults.data(forKey: ArchiveFolderAccess.bookmarkKey), existingData)
            XCTAssertEqual(fixture.bookmarks.activeCount, 0)
        }
    }

    @MainActor
    func testConcurrentDownloadsShareOnePicker() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let gate = TestGate()
        var pickerCount = 0
        let access = fixture.access {
            pickerCount += 1
            await gate.wait()
            return fixture.folder
        }

        let first = Task { @MainActor in try await access.withFolder { $0 } }
        await gate.waitUntilEntered()
        let second = Task { @MainActor in try await access.withFolder { $0 } }
        await gate.open()
        let folders = try await [first.value, second.value]

        XCTAssertEqual(folders, [fixture.folder, fixture.folder])
        XCTAssertEqual(pickerCount, 1)
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testFolderLostDuringTransactionRequiresReauthorization() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        _ = fixture.authorize(fixture.folder)
        let replacement = fixture.root.appendingPathComponent("Replacement", isDirectory: true)
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: false)
        let access = fixture.access { replacement }

        do {
            try await access.withFolder { _ in throw ArchiveFolderError.folderUnavailable }
            XCTFail("Expected unavailable directory.")
        } catch ArchiveFolderError.folderUnavailable {
            XCTAssertNil(fixture.defaults.data(forKey: ArchiveFolderAccess.bookmarkKey))
        }

        let selected = try await access.withFolder { $0 }
        XCTAssertEqual(selected, replacement)
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testRevealRequiresExistingAuthorizationWithoutPrompting() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let access = fixture.access {
            XCTFail("Finder reveal should not ask for a new folder.")
            return nil
        }

        do {
            _ = try await access.withFolder(allowChoosing: false) { $0 }
            XCTFail("Expected missing archive authorization.")
        } catch ArchiveFolderError.folderUnavailable {
            XCTAssertEqual(fixture.bookmarks.activeCount, 0)
        }
    }
}

@MainActor
final class ArchiveAccessFixture {
    let root: URL
    let folder: URL
    let defaults: UserDefaults
    let bookmarks = ArchiveBookmarkFixture()
    private let suite: String

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("bing wallpaper", isDirectory: true)
        let suite = "com.bingwallpaperlight.tests.\(UUID().uuidString)"
        self.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        self.suite = suite
        self.root = root
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func access(choose: @escaping @MainActor () async -> URL?) -> ArchiveFolderAccess {
        ArchiveFolderAccess(defaults: defaults, bookmarks: bookmarks, chooseFolder: choose)
    }

    func authorize(_ folder: URL, stale: Bool = false) -> Data {
        let data = bookmarks.record(folder, stale: stale)
        defaults.set(data, forKey: ArchiveFolderAccess.bookmarkKey)
        return data
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
final class ArchiveBookmarkFixture: ArchiveBookmarking {
    private var records: [Data: (folder: URL, isStale: Bool)] = [:]
    private var scopes: [URL: Int] = [:]
    private(set) var implicitStops = 0
    private(set) var createdDuringExplicitAccess = false
    var denied: Set<URL> = []

    var activeCount: Int { scopes.values.reduce(0, +) }

    func record(_ folder: URL, stale: Bool = false) -> Data {
        let data = Data(UUID().uuidString.utf8)
        records[data] = (folder, stale)
        return data
    }

    func create(for folder: URL) throws -> Data {
        createdDuringExplicitAccess = (scopes[folder] ?? 0) > 0
        return record(folder)
    }

    func resolve(_ data: Data) throws -> (folder: URL, isStale: Bool) {
        guard let record = records[data] else { throw ArchiveFolderError.folderUnavailable }
        return record
    }

    func startAccessing(_ folder: URL) -> Bool {
        guard !denied.contains(folder) else { return false }
        scopes[folder, default: 0] += 1
        return true
    }

    func stopAccessing(_ folder: URL) {
        if (scopes[folder] ?? 0) > 0 {
            scopes[folder, default: 0] -= 1
        } else {
            implicitStops += 1
        }
    }
}
