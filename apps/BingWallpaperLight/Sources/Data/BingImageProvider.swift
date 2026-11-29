import Foundation
import OSLog

enum BingImageEndpoint {
    static let downloadHosts = ["www.bing.com", "ts1.tc.mm.bing.net"]
    private static let metadataHosts = Set(downloadHosts + ["bing.com", "cn.bing.com"])

    static func isImageID(_ value: String) -> Bool {
        value.range(of: #"\AOHR\.[A-Za-z0-9._-]{1,160}_ZH-CN[0-9]{1,20}\z"#, options: .regularExpression) != nil
    }

    static func imageID(from urlbase: String) -> String? {
        guard let components = URLComponents(string: urlbase),
              components.path == "/th",
              components.user == nil, components.password == nil, components.fragment == nil,
              components.port == nil || components.port == 443 else {
            return nil
        }

        if let host = components.host?.lowercased() {
            guard metadataHosts.contains(host), components.scheme == "https" || components.scheme == "http" else {
                return nil
            }
        } else {
            guard components.scheme == nil, urlbase.hasPrefix("/th?") else { return nil }
        }

        let identifiers = components.queryItems?.filter { $0.name == "id" } ?? []
        guard identifiers.count == 1, let identifier = identifiers.first?.value, isImageID(identifier) else {
            return nil
        }
        return identifier
    }

    static func url(host: String, imageID: String, variant: WallpaperVariant) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/th"
        components.queryItems = [queryItem(imageID: imageID, variant: variant)]
        return components.url!
    }

    static func allows(_ url: URL, imageID: String, variant: WallpaperVariant) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else {
            return false
        }

        return components.scheme == "https"
            && downloadHosts.contains(host)
            && (components.port == nil || components.port == 443)
            && components.user == nil
            && components.password == nil
            && components.fragment == nil
            && components.path == "/th"
            && components.queryItems == [queryItem(imageID: imageID, variant: variant)]
    }

    private static func queryItem(imageID: String, variant: WallpaperVariant) -> URLQueryItem {
        URLQueryItem(name: "id", value: "\(imageID)_\(variant.rawValue).jpg")
    }
}

struct BingImageProvider: WallpaperImageProvider {
    private struct Request: Hashable, Sendable {
        let imageID: String
        let variant: WallpaperVariant
    }

    private let cache: WallpaperCache
    private let session: URLSession
    private let requests = SharedRequests<Request, WallpaperAsset>()
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "images")

    init(cache: WallpaperCache = WallpaperCache(), session: URLSession = Self.makeSession()) {
        self.cache = cache
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    func asset(for wallpaper: Wallpaper, variant: WallpaperVariant) async throws -> WallpaperAsset {
        try Task.checkCancellation()
        guard BingImageEndpoint.isImageID(wallpaper.imageID) else {
            throw WallpaperImageError.invalidImageID
        }

        let request = Request(imageID: wallpaper.imageID, variant: variant)
        return try await requests.value(for: request) {
            let destination = cache.imageURL(imageID: request.imageID, variant: request.variant)
            if let dimensions = try? JPEGValidator.validate(destination, as: request.variant) {
                return makeAsset(request: request, file: destination, dimensions: dimensions)
            }

            return try await fetch(request, destination: destination)
        }
    }

    private func fetch(_ request: Request, destination: URL) async throws -> WallpaperAsset {
        let redirects = RestrictedRedirects { url in
            BingImageEndpoint.allows(url, imageID: request.imageID, variant: request.variant)
        }
        var lastError = WallpaperImageError.transport
        for host in BingImageEndpoint.downloadHosts {
            try Task.checkCancellation()
            let url = BingImageEndpoint.url(host: host, imageID: request.imageID, variant: request.variant)
            do {
                return try await download(url, request: request, destination: destination, redirects: redirects)
            } catch let error as WallpaperImageError {
                try Task.checkCancellation()
                if error == .cacheWriteFailed {
                    throw error
                }
                lastError = error
                logger.error("Bing image request failed at \(host, privacy: .public).")
            }
        }

        if request.variant == .uhd {
            switch lastError {
            case .httpStatus(404), .httpStatus(410), .invalidJPEG, .insufficientResolution:
                throw WallpaperImageError.originalUnavailable
            default:
                break
            }
        }
        throw lastError
    }

    private func download(
        _ url: URL, request: Request, destination: URL, redirects: RestrictedRedirects
    ) async throws -> WallpaperAsset {
        let temporaryFile: URL
        let response: URLResponse
        do {
            (temporaryFile, response) = try await session.download(from: url, delegate: redirects)
        } catch {
            try Task.checkCancellation()
            throw WallpaperImageError.transport
        }
        defer { try? FileManager.default.removeItem(at: temporaryFile) }
        try Task.checkCancellation()

        guard let http = response as? HTTPURLResponse, let finalURL = http.url, redirects.allows(finalURL) else {
            throw WallpaperImageError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw WallpaperImageError.httpStatus(http.statusCode)
        }
        if let mime = http.mimeType?.lowercased(), !["image/jpeg", "image/jpg", "application/octet-stream"].contains(mime) {
            throw WallpaperImageError.invalidJPEG
        }
        if http.expectedContentLength > 0 {
            let size = try? temporaryFile.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, Int64(size) == http.expectedContentLength else {
                throw WallpaperImageError.invalidJPEG
            }
        }

        let dimensions = try JPEGValidator.validate(temporaryFile, as: request.variant)
        try Task.checkCancellation()
        do {
            try await cache.storeImage(from: temporaryFile, to: destination)
        } catch {
            try Task.checkCancellation()
            throw WallpaperImageError.cacheWriteFailed
        }

        return makeAsset(request: request, file: destination, dimensions: dimensions)
    }

    private func makeAsset(request: Request, file: URL, dimensions: PixelDimensions) -> WallpaperAsset {
        WallpaperAsset(localURL: file, imageID: request.imageID, variant: request.variant, dimensions: dimensions)
    }
}
