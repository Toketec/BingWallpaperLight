import Foundation
import ImageIO
import XCTest
@testable import BingWallpaperLight

final class WallpaperArchiveTests: XCTestCase {
    @MainActor
    func testSavesBingUHDBytesAndReusesExistingFileOffline() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        _ = fixture.authorize(fixture.folder)
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let provider = SystemImageFixture(file: source)
        let archive = WallpaperArchive(folderAccess: fixture.access { nil }, images: provider)
        let wallpaper = SystemWallpaperFixture.current

        let first = try await archive.save(wallpaper)
        XCTAssertEqual(first.disposition, .saved)
        XCTAssertEqual(first.fileURL.lastPathComponent, "Bing-2026-11-29-zh-CN.jpg")
        XCTAssertEqual(try Data(contentsOf: first.fileURL), try Data(contentsOf: source))
        XCTAssertEqual(try JPEGValidator.validate(first.fileURL, as: .uhd), PixelDimensions(width: 3840, height: 2160))

        let offline = SystemImageFixture(file: source) { _ in throw WallpaperImageError.transport }
        let restarted = WallpaperArchive(folderAccess: fixture.access { nil }, images: offline)
        let repeated = try await restarted.save(wallpaper)

        XCTAssertEqual(repeated.disposition, .reused)
        XCTAssertEqual(repeated.fileURL, first.fileURL)
        let requests = await offline.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testConcurrentSavePublishesOneFileAndLosingWriterReusesIt() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        _ = fixture.authorize(fixture.folder)
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let gate = TestGate()
        let provider = SystemImageFixture(file: source) { _ in await gate.wait() }
        let archive = WallpaperArchive(folderAccess: fixture.access { nil }, images: provider)

        async let first = archive.save(SystemWallpaperFixture.history)
        async let second = archive.save(SystemWallpaperFixture.history)
        await gate.waitUntilEntered()
        await gate.open()
        let results = try await [first, second]

        XCTAssertEqual(results.filter { $0.disposition == .saved }.count, 1)
        XCTAssertEqual(results.filter { $0.disposition == .reused }.count, 1)
        XCTAssertEqual(results[0].fileURL, results[1].fileURL)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), ["Bing-2026-10-31-zh-CN.jpg"])
    }

    @MainActor
    func testInvalidExistingFileAndSymlinkArePreserved() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        _ = fixture.authorize(fixture.folder)
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let provider = SystemImageFixture(file: source)
        let archive = WallpaperArchive(folderAccess: fixture.access { nil }, images: provider)
        let destination = fixture.folder.appendingPathComponent("Bing-2026-11-29-zh-CN.jpg")
        let contents = Data("keep this file".utf8)
        try contents.write(to: destination)

        do {
            _ = try await archive.save(SystemWallpaperFixture.current)
            XCTFail("Expected a conflict.")
        } catch WallpaperArchiveError.conflictingFile {
            XCTAssertEqual(try Data(contentsOf: destination), contents)
        }

        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: source)
        do {
            _ = try await archive.save(SystemWallpaperFixture.current)
            XCTFail("A symlink must not count as a downloaded original.")
        } catch WallpaperArchiveError.conflictingFile {
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination.path), source.path)
        }
        let requests = await provider.requests
        XCTAssertTrue(requests.isEmpty)
    }

    @MainActor
    func testFailedDownloadAndInvalidJPEGLeaveNoStagingFiles() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        _ = fixture.authorize(fixture.folder)
        let invalid = fixture.root.appendingPathComponent("invalid.jpg")
        try Data("not JPEG".utf8).write(to: invalid)
        let unavailable = SystemImageFixture(file: invalid) { _ in throw WallpaperImageError.originalUnavailable }
        let failing = WallpaperArchive(folderAccess: fixture.access { nil }, images: unavailable)
        do {
            _ = try await failing.save(SystemWallpaperFixture.current)
            XCTFail("Expected missing original.")
        } catch WallpaperImageError.originalUnavailable {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), [])
        }

        let malformed = WallpaperArchive(folderAccess: fixture.access { nil }, images: SystemImageFixture(file: invalid))
        do {
            _ = try await malformed.save(SystemWallpaperFixture.current)
            XCTFail("Expected invalid JPEG to fail validation before publication.")
        } catch WallpaperArchiveError.writeFailed {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), [])
        }
        XCTAssertEqual(fixture.bookmarks.activeCount, 0)
    }

    @MainActor
    func testFinderOnlyReceivesLiveReceiptFromAuthorizedFolder() async throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        _ = fixture.authorize(fixture.folder)
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        var revealed: [URL] = []
        let archive = WallpaperArchive(
            folderAccess: fixture.access { nil }, images: SystemImageFixture(file: source)
        ) {
            XCTAssertGreaterThan(fixture.bookmarks.activeCount, 0)
            revealed.append($0)
        }
        let correct = try await archive.save(SystemWallpaperFixture.history)
        try await archive.reveal(correct)
        XCTAssertEqual(revealed, [correct.fileURL])

        let other = fixture.root.appendingPathComponent("another directory", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        _ = fixture.authorize(other)
        do {
            try await archive.reveal(correct)
            XCTFail("Receipt points outside the active scope.")
        } catch WallpaperArchiveError.receiptUnavailable {
            XCTAssertEqual(revealed.count, 1)
        }

        _ = fixture.authorize(fixture.folder)
        try FileManager.default.removeItem(at: correct.fileURL)
        do {
            try await archive.reveal(correct)
            XCTFail("A missing file cannot be revealed.")
        } catch WallpaperArchiveError.receiptUnavailable {
            XCTAssertEqual(revealed.count, 1)
        }
    }

    @MainActor
    func testExclusivePublicationNeverOverwritesACompetingWriter() throws {
        let fixture = try ArchiveAccessFixture()
        defer { fixture.cleanUp() }
        let source = try SystemWallpaperFixture.makeJPEG(in: fixture.root)
        let destination = fixture.folder.appendingPathComponent("Bing-2026-11-29-zh-CN.jpg")
        let firstWriter = Data("a concurrently written file".utf8)
        try firstWriter.write(to: destination)

        XCTAssertFalse(try UHDFilePublication.copy(from: source, to: destination, replacing: false))
        XCTAssertEqual(try Data(contentsOf: destination), firstWriter)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), [destination.lastPathComponent])
    }
}

enum SystemWallpaperFixture {
    static let current = Wallpaper(
        id: WallpaperID(date: WallpaperDate(bingDate: "20261129")!),
        imageID: "OHR.SommaroyBridge_ZH-CN0060105443", title: nil, copyright: nil
    )
    static let history = Wallpaper(
        id: WallpaperID(date: WallpaperDate(bingDate: "20261031")!),
        imageID: "OHR.FrankfurtHalloween_ZH-CN5998782698", title: nil, copyright: nil
    )

    static func makeJPEG(in directory: URL) throws -> URL {
        let file = directory.appendingPathComponent("fixture-UHD.jpg")
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 3840, height: 2160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.25, green: 0.42, blue: 0.55, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 3840, height: 2160))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return file
    }
}

actor SystemImageFixture: WallpaperImageProvider {
    private let file: URL
    private let beforeResponding: @Sendable (Wallpaper) async throws -> Void
    private(set) var requests: [WallpaperVariant] = []

    init(file: URL, beforeResponding: @escaping @Sendable (Wallpaper) async throws -> Void = { _ in }) {
        self.file = file
        self.beforeResponding = beforeResponding
    }

    func asset(for wallpaper: Wallpaper, variant: WallpaperVariant) async throws -> WallpaperAsset {
        requests.append(variant)
        try await beforeResponding(wallpaper)
        return WallpaperAsset(
            localURL: file, imageID: wallpaper.imageID, variant: variant,
            dimensions: PixelDimensions(width: 3840, height: 2160)
        )
    }
}
