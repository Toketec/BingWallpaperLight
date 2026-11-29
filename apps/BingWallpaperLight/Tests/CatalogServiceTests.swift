import Foundation
import XCTest
@testable import BingWallpaperLight

final class CatalogServiceTests: XCTestCase {
    func testLatestUsesChinaReleaseDateAndExcludesFutureRecords() async throws {
        let feed = try fixture("recent")
        URLProtocolStub.configure { _ in .init(body: feed) }
        let service = try makeService()

        let page = try await service.latest()

        XCTAssertEqual(page.wallpapers.map(\.id.date.isoDate), ["2026-11-28", "2026-11-27", "2026-11-26"])
        XCTAssertEqual(page.wallpapers.first?.imageID, "OHR.VltavaPrague_ZH-CN9898139716")
        XCTAssertEqual(page.status, .fresh)
        XCTAssertTrue(page.missingDates.isEmpty)
        XCTAssertEqual(URLProtocolStub.requests.first?.url, BingRecentSource.endpoint)
    }

    func testHistoryFiltersWrongMonthAndLetsOfficialRecordsWin() async throws {
        let recent = try fixture("recent")
        let archive = try fixture("november")
        URLProtocolStub.configure { request in
            .init(body: request.url?.host == "www.bing.com" ? recent : archive)
        }

        let page = try await makeService().history(year: 2026, month: 11)

        XCTAssertEqual(page.wallpapers.map(\.id.date.isoDate), ["2026-11-28", "2026-11-27", "2026-11-26", "2026-11-01"])
        XCTAssertEqual(page.wallpapers[1].imageID, "OHR.FaceCanyon_ZH-CN9505064248")
        XCTAssertEqual(page.wallpapers.last?.imageID, "OHR.SchwarzwaldAutumn_ZH-CN6323627599")
        XCTAssertEqual(page.status, .partial)
        XCTAssertEqual(page.issues, [.invalidPayload(.archive)])
        XCTAssertTrue(page.missingDates.contains { $0.day == 18 })
        XCTAssertEqual(page.unpublishedDates.map(\.day), [29, 30])
        XCTAssertTrue(URLProtocolStub.requests.contains { $0.url?.path.hasSuffix("/2026/11/all.json") == true })
    }

    func testOlderMonthUsesArchiveWithoutNewRecentRequestAndDeduplicates() async throws {
        let archive = try fixture("october")
        URLProtocolStub.configure { _ in .init(body: archive) }

        let page = try await makeService().history(year: 2026, month: 10)

        XCTAssertEqual(page.wallpapers.map(\.id.date.isoDate), ["2026-10-31", "2026-10-30"])
        XCTAssertEqual(page.wallpapers.last?.imageID, "OHR.AutumnCranes_ZH-CN5772055404")
        XCTAssertEqual(URLProtocolStub.requests.count, 1)
        XCTAssertEqual(URLProtocolStub.requests.first?.url?.host, "raw.githubusercontent.com")
    }

    func testEmptyAndBrokenResponsesPreserveLastValidSnapshot() async throws {
        let feed = try fixture("recent")
        let broken = try fixture("invalid")
        let cache = try makeCache()
        let service = try makeService(cache: cache)
        URLProtocolStub.configure { _ in .init(body: feed) }
        let original = try await service.latest()

        URLProtocolStub.configure { _ in .init(body: Data(#"{"images":[]}"#.utf8)) }
        let empty = try await service.latest()
        XCTAssertTrue(empty.wallpapers.isEmpty)
        XCTAssertEqual(empty.status, .fresh)

        URLProtocolStub.configure { _ in .init(body: broken) }
        let stale = try await makeService(cache: cache).latest()
        XCTAssertEqual(stale.wallpapers, original.wallpapers)
        XCTAssertEqual(stale.status, .stale)
        XCTAssertEqual(stale.issues, [.invalidPayload(.bing)])
    }

    func testIntactArchiveCacheSurvivesHTTPFailure() async throws {
        let archive = try fixture("october")
        let cache = try makeCache()
        URLProtocolStub.configure { _ in .init(body: archive) }
        let first = try await makeService(cache: cache).history(year: 2026, month: 10)

        URLProtocolStub.configure { _ in .init(status: 503) }
        let fallback = try await makeService(cache: cache).history(year: 2026, month: 10)

        XCTAssertEqual(fallback.wallpapers, first.wallpapers)
        XCTAssertEqual(fallback.status, .stale)
        XCTAssertEqual(fallback.issues, [.httpStatus(.archive, 503)])
    }

    func testArchiveFailurePreservesRecentCoverageAndReportsPartialPage() async throws {
        let feed = try fixture("recent")
        URLProtocolStub.configure { request in
            request.url?.host == "www.bing.com" ? .init(body: feed) : .init(status: 503)
        }

        let page = try await makeService().history(year: 2026, month: 11)
        XCTAssertEqual(page.wallpapers.count, 3)
        XCTAssertEqual(page.status, .partial)
        XCTAssertEqual(page.issues, [.httpStatus(.archive, 503)])
    }

    func testFutureAndEmptyMonthsDifferFromArchiveFailure() async throws {
        URLProtocolStub.configure { _ in .init(body: Data(#"{"images":[]}"#.utf8)) }
        let service = try makeService()

        let future = try await service.history(year: 2026, month: 12)
        XCTAssertTrue(future.wallpapers.isEmpty)
        XCTAssertTrue(future.missingDates.isEmpty)
        XCTAssertEqual(future.unpublishedDates.count, 31)
        XCTAssertTrue(URLProtocolStub.requests.isEmpty)

        let empty = try await service.history(year: 2026, month: 10)
        XCTAssertTrue(empty.wallpapers.isEmpty)
        XCTAssertEqual(empty.missingDates.count, 31)
        XCTAssertTrue(empty.issues.isEmpty)

        URLProtocolStub.configure { _ in .init(status: 404) }
        do {
            _ = try await service.history(year: 2026, month: 10)
            XCTFail("Expected a typed archive error")
        } catch let error as CatalogError {
            XCTAssertEqual(error, .httpStatus(.archive, 404))
        }
    }

    func testMissingCurrentDayIsUnpublishedWhenLiveFeedEndsYesterday() async throws {
        let recent = try fixture("recent")
        URLProtocolStub.configure { request in
            request.url?.host == "www.bing.com"
                ? .init(body: recent)
                : .init(body: Data(#"{"images":[]}"#.utf8))
        }
        let cache = try makeCache()
        let service = try makeService(cache: cache, date: "2026-11-29T02:00:00Z")

        let page = try await service.history(year: 2026, month: 11)
        XCTAssertEqual(page.unpublishedDates.map(\.day), [29, 30])
        XCTAssertFalse(page.missingDates.contains { $0.day == 29 })
    }

    private func fixture(_ key: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "CatalogSamples", withExtension: "json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try JSONSerialization.data(withJSONObject: try XCTUnwrap(object[key]))
    }

    private func makeCache() throws -> WallpaperCache {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return WallpaperCache(root: directory)
    }

    private func makeService(cache: WallpaperCache? = nil, date: String = "2026-11-28T12:00:00Z") throws -> CatalogService {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: date))
        let session = URLProtocolStub.makeSession()
        addTeardownBlock { session.invalidateAndCancel() }
        return try CatalogService(cache: cache ?? makeCache(), session: session, now: { now })
    }
}
