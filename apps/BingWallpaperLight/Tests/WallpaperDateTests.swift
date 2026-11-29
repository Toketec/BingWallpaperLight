import Foundation
import XCTest
@testable import BingWallpaperLight

final class WallpaperDateTests: XCTestCase {
    func testAcceptsOnlyValidGregorianDatesAndASCIIFormat() throws {
        XCTAssertEqual(WallpaperDate(bingDate: "20240229")?.isoDate, "2024-02-29")
        for invalid in ["20260229", "20261131", "20261301", "20261100", "00001128", "2026-11-28", "２０２６１１２８"] {
            XCTAssertNil(WallpaperDate(bingDate: invalid), invalid)
        }
    }

    func testBeijingMidnightOnMonthBoundary() throws {
        let formatter = ISO8601DateFormatter()
        let before = try XCTUnwrap(formatter.date(from: "2026-10-31T15:59:59Z"))
        let midnight = try XCTUnwrap(formatter.date(from: "2026-10-31T16:00:00Z"))
        let lastOctober = WallpaperDate.inChina(containing: before)
        let firstNovember = WallpaperDate.inChina(containing: midnight)

        XCTAssertEqual(lastOctober.isoDate, "2026-10-31")
        XCTAssertEqual(firstNovember.isoDate, "2026-11-01")
        XCTAssertEqual(lastOctober.addingDays(1), firstNovember)
        XCTAssertLessThan(lastOctober, firstNovember)
    }

    func testCodableRoundTripUsesValidatedDate() throws {
        let date = try XCTUnwrap(WallpaperDate(bingDate: "20261128"))
        let encoded = try JSONEncoder().encode(date)
        XCTAssertEqual(try JSONDecoder().decode(WallpaperDate.self, from: encoded), date)
        XCTAssertThrowsError(try JSONDecoder().decode(WallpaperDate.self, from: Data(#""20260931""#.utf8)))
        XCTAssertEqual(WallpaperID(date: date).market, "zh-CN")
    }

    func testMetadataIdentifiersNeverForwardSizingOrUnknownHosts() {
        let identifier = "OHR.VltavaPrague_ZH-CN9898139716"
        XCTAssertEqual(BingImageEndpoint.imageID(from: "/th?id=\(identifier)&w=1920"), identifier)
        XCTAssertEqual(BingImageEndpoint.imageID(from: "http://cn.bing.com/th?id=\(identifier)"), identifier)
        XCTAssertNil(BingImageEndpoint.imageID(from: "https://invalid.example/th?id=\(identifier)"))
        XCTAssertNil(BingImageEndpoint.imageID(from: "//www.bing.com/th?id=\(identifier)"))
        XCTAssertNil(BingImageEndpoint.imageID(from: "/th?id=\(identifier)&id=other"))
        XCTAssertNil(BingImageEndpoint.imageID(from: "/th?id=OHR.Image_EN-US123456"))
        XCTAssertFalse(BingImageEndpoint.isImageID(identifier + "\n"))
    }
}
