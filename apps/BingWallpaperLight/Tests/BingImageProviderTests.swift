import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BingWallpaperLight

final class BingImageProviderTests: XCTestCase {
    private static let wallpaper = Wallpaper(
        id: WallpaperID(date: WallpaperDate(bingDate: "20261128")!),
        imageID: "OHR.VltavaPrague_ZH-CN9898139716",
        title: nil, copyright: nil
    )

    func testBuildsCanonicalVariantURLsAndRejectsRedirectChanges() throws {
        let identifier = Self.wallpaper.imageID
        let browse = BingImageEndpoint.url(host: "www.bing.com", imageID: identifier, variant: .browse)
        let uhd = BingImageEndpoint.url(host: "ts1.tc.mm.bing.net", imageID: identifier, variant: .uhd)

        XCTAssertEqual(browse.absoluteString, "https://www.bing.com/th?id=\(identifier)_1280x720.jpg")
        XCTAssertEqual(uhd.absoluteString, "https://ts1.tc.mm.bing.net/th?id=\(identifier)_UHD.jpg")
        XCTAssertTrue(BingImageEndpoint.allows(uhd, imageID: identifier, variant: .uhd))
        XCTAssertFalse(BingImageEndpoint.allows(browse, imageID: identifier, variant: .uhd))

        for url in [
            "http://www.bing.com/th?id=\(identifier)_UHD.jpg",
            "https://www.bing.com.example.net/th?id=\(identifier)_UHD.jpg",
            "https://www.bing.com:1234/th?id=\(identifier)_UHD.jpg",
            "https://www.bing.com/th?id=\(identifier)_UHD.jpg&w=1920",
            "https://www.bing.com/th?id=OHR.Other_ZH-CN123_UHD.jpg"
        ] {
            XCTAssertFalse(BingImageEndpoint.allows(try XCTUnwrap(URL(string: url)), imageID: identifier, variant: .uhd))
        }
    }

    func testThumbnailAndBrowseUseSeparateDownloadAndCacheKeys() async throws {
        let thumbnail = try jpeg(width: 400, height: 240)
        let browse = try jpeg(width: 1280, height: 720)
        URLProtocolStub.configure { request in
            Self.imageReply(request.url?.query?.hasSuffix("_400x240.jpg") == true ? thumbnail : browse)
        }
        let provider = BingImageProvider(cache: try makeCache(), session: makeSession())
        let small = try await provider.asset(for: Self.wallpaper, variant: .thumbnail)
        let detail = try await provider.asset(for: Self.wallpaper, variant: .browse)
        _ = try await provider.asset(for: Self.wallpaper, variant: .thumbnail)

        XCTAssertEqual(small.dimensions, PixelDimensions(width: 400, height: 240))
        XCTAssertEqual(detail.dimensions, PixelDimensions(width: 1280, height: 720))
        XCTAssertNotEqual(small.localURL, detail.localURL)
        XCTAssertEqual(URLProtocolStub.requests.compactMap { $0.url?.query }, [
            "id=\(Self.wallpaper.imageID)_400x240.jpg",
            "id=\(Self.wallpaper.imageID)_1280x720.jpg"
        ])
    }

    func testBrowsingRejectsOversizedResponsesWithoutRequestingUHD() async throws {
        let larger = try jpeg(width: 1920, height: 1080)
        URLProtocolStub.configure { _ in Self.imageReply(larger) }
        let cache = try makeCache()
        let provider = BingImageProvider(cache: cache, session: makeSession())

        for variant in [WallpaperVariant.thumbnail, .browse] {
            do {
                _ = try await provider.asset(for: Self.wallpaper, variant: variant)
                XCTFail("Expected a mismatched rendition.")
            } catch let error as WallpaperImageError {
                XCTAssertEqual(error, .unexpectedResolution)
            }
            let file = cache.imageURL(imageID: Self.wallpaper.imageID, variant: variant)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
        let requests = URLProtocolStub.requests.compactMap { $0.url?.query }
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests.allSatisfy { !$0.hasSuffix("_UHD.jpg") })
    }

    func testUHDIsPublishedWithOriginalBytesAndReused() async throws {
        let data = try jpeg(width: 3840, height: 2160)
        URLProtocolStub.configure { _ in Self.imageReply(data) }
        let provider = BingImageProvider(cache: try makeCache(), session: makeSession())

        let first = try await provider.asset(for: Self.wallpaper, variant: .uhd)
        let second = try await provider.asset(for: Self.wallpaper, variant: .uhd)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.dimensions, PixelDimensions(width: 3840, height: 2160))
        XCTAssertEqual(first.variant, .uhd)
        XCTAssertEqual(try Data(contentsOf: first.localURL), data)
        XCTAssertEqual(URLProtocolStub.requests.count, 1)
    }

    func testFallbackUsesSameVariantAndRetryRecoversAfterTransportFailure() async throws {
        let data = try jpeg(width: 1280, height: 720)
        let provider = BingImageProvider(cache: try makeCache(), session: makeSession())

        URLProtocolStub.configure { _ in .init(failure: .timedOut) }
        do {
            _ = try await provider.asset(for: Self.wallpaper, variant: .browse)
            XCTFail("Expected a transport error")
        } catch let error as WallpaperImageError {
            XCTAssertEqual(error, .transport)
        }

        URLProtocolStub.configure { request in
            request.url?.host == "www.bing.com" ? .init(status: 503) : Self.imageReply(data)
        }
        let asset = try await provider.asset(for: Self.wallpaper, variant: .browse)

        XCTAssertEqual(asset.dimensions, PixelDimensions(width: 1280, height: 720))
        XCTAssertEqual(URLProtocolStub.requests.compactMap { $0.url?.host }, BingImageEndpoint.downloadHosts)
        XCTAssertTrue(URLProtocolStub.requests.allSatisfy { $0.url?.query?.hasSuffix("_1280x720.jpg") == true })
    }

    func testRejectsReducedImageForUHDAndDoesNotPublish() async throws {
        let browse = try jpeg(width: 1280, height: 720)
        URLProtocolStub.configure { _ in Self.imageReply(browse) }
        let cache = try makeCache()
        let provider = BingImageProvider(cache: cache, session: makeSession())

        do {
            _ = try await provider.asset(for: Self.wallpaper, variant: .uhd)
            XCTFail("Expected original unavailable")
        } catch let error as WallpaperImageError {
            XCTAssertEqual(error, .originalUnavailable)
        }

        let destination = cache.imageURL(imageID: Self.wallpaper.imageID, variant: .uhd)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testRejectsTruncatedJPEGAndRecoversFromCorruptCache() async throws {
        let complete = try jpeg(width: 1280, height: 720)
        let truncated = Data(complete.dropLast(2))
        let cache = try makeCache()
        let destination = cache.imageURL(imageID: Self.wallpaper.imageID, variant: .browse)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try truncated.write(to: destination)
        URLProtocolStub.configure { _ in Self.imageReply(truncated) }
        let provider = BingImageProvider(cache: cache, session: makeSession())

        do {
            _ = try await provider.asset(for: Self.wallpaper, variant: .browse)
            XCTFail("Expected corrupt JPEG to be rejected")
        } catch let error as WallpaperImageError {
            XCTAssertEqual(error, .invalidJPEG)
        }

        let cacheEntries = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        XCTAssertEqual(cacheEntries, [destination.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: destination), truncated)
        URLProtocolStub.configure { _ in Self.imageReply(complete) }
        let recovered = try await provider.asset(for: Self.wallpaper, variant: .browse)
        XCTAssertEqual(try Data(contentsOf: recovered.localURL), complete)
    }

    func testRejectsUntrustedResponseURLBeforePublishing() async throws {
        let data = try jpeg(width: 1280, height: 720)
        let untrusted = try XCTUnwrap(URL(string: "https://example.net/image.jpg"))
        URLProtocolStub.configure { _ in
            var reply = Self.imageReply(data)
            reply.responseURL = untrusted
            return reply
        }
        let cache = try makeCache()
        let provider = BingImageProvider(cache: cache, session: makeSession())

        do {
            _ = try await provider.asset(for: Self.wallpaper, variant: .browse)
            XCTFail("Expected the final URL to be rejected")
        } catch let error as WallpaperImageError {
            XCTAssertEqual(error, .invalidResponse)
        }

        let destination = cache.imageURL(imageID: Self.wallpaper.imageID, variant: .browse)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testCancellingOneSubscriberKeepsSharedDownloadForAnother() async throws {
        let data = try jpeg(width: 1280, height: 720)
        URLProtocolStub.configure { _ in Self.imageReply(data, delay: 0.55) }
        let provider = BingImageProvider(cache: try makeCache(), session: makeSession())

        let first = Task { try await provider.asset(for: Self.wallpaper, variant: .browse) }
        let second = Task { try await provider.asset(for: Self.wallpaper, variant: .browse) }
        try await waitForRequest()
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()

        do {
            _ = try await first.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // The other request continues.
        }

        let result = try await second.value
        XCTAssertEqual(result.dimensions, PixelDimensions(width: 1280, height: 720))
        XCTAssertEqual(URLProtocolStub.requests.count, 1)
    }

    func testCancellingOnlySubscriberDoesNotPublishAndCanRetry() async throws {
        let data = try jpeg(width: 1280, height: 720)
        URLProtocolStub.configure { _ in Self.imageReply(data, delay: 0.55) }
        let cache = try makeCache()
        let provider = BingImageProvider(cache: cache, session: makeSession())

        let request = Task { try await provider.asset(for: Self.wallpaper, variant: .browse) }
        try await waitForRequest()
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Cancellation does not publish a cache file.
        }

        let destination = cache.imageURL(imageID: Self.wallpaper.imageID, variant: .browse)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        URLProtocolStub.configure { _ in Self.imageReply(data) }
        let asset = try await provider.asset(for: Self.wallpaper, variant: .browse)
        XCTAssertEqual(try Data(contentsOf: asset.localURL), data)
    }

    private static func imageReply(_ body: Data, delay: TimeInterval = 0) -> URLProtocolStub.Reply {
        .init(headers: ["Content-Type": "image/jpeg", "Content-Length": String(body.count)], body: body, delay: delay)
    }

    private func waitForRequest() async throws {
        for _ in 0..<300 {
            if !URLProtocolStub.requests.isEmpty { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("URLProtocol request did not start within three seconds.")
        throw URLError(.timedOut)
    }

    private func makeCache() throws -> WallpaperCache {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return WallpaperCache(root: directory)
    }

    private func makeSession() -> URLSession {
        let session = URLProtocolStub.makeSession()
        addTeardownBlock { session.invalidateAndCancel() }
        return session
    }

    private func jpeg(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
