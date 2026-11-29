import Foundation

enum CatalogRequest: Hashable, Sendable {
    case recent
    case month(year: Int, month: Int)

    var source: CatalogSource {
        switch self {
        case .recent: return .bing
        case .month: return .archive
        }
    }

    var endpoint: URL {
        switch self {
        case .recent:
            return BingRecentSource.endpoint
        case let .month(year, month):
            return MonthlyArchiveSource.endpoint(year: year, month: month)
        }
    }

    func includes(_ date: WallpaperDate) -> Bool {
        switch self {
        case .recent:
            return true
        case let .month(year, month):
            return date.year == year && date.month == month
        }
    }
}

enum BingRecentSource {
    static let endpoint = URL(string: "https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=8&mkt=zh-CN")!
}

enum MonthlyArchiveSource {
    private static let root = URL(string: "https://raw.githubusercontent.com/Zhu-junwei/bing-wallpaper-archive/master/")!

    static func endpoint(year: Int, month: Int) -> URL {
        root.appendingPathComponent(String(format: "%04d/%02d/all.json", year, month))
    }
}

struct CatalogSnapshot: Codable, Sendable {
    let wallpapers: [Wallpaper]
    let fetchedAt: Date
    let hasInvalidRecords: Bool
}

struct CatalogSources: Sendable {
    let session: URLSession

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    func fetch(_ request: CatalogRequest, fetchedAt: Date) async throws -> CatalogSnapshot {
        let endpoint = request.endpoint
        let redirects = RestrictedRedirects { url in
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            return components?.scheme == "https"
                && components?.host?.lowercased() == endpoint.host
                && (components?.port == nil || components?.port == 443)
                && components?.user == nil
                && components?.password == nil
                && components?.path == endpoint.path
                && components?.percentEncodedQuery == URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: endpoint, delegate: redirects)
            try Task.checkCancellation()
        } catch {
            try Task.checkCancellation()
            throw CatalogError.transport(request.source)
        }

        guard let http = response as? HTTPURLResponse,
              let url = http.url, redirects.allows(url) else {
            throw CatalogError.invalidResponse(request.source)
        }
        guard http.statusCode == 200 else {
            throw CatalogError.httpStatus(request.source, http.statusCode)
        }

        guard let payload = try? JSONDecoder().decode(CatalogPayload.self, from: data) else {
            throw CatalogError.invalidPayload(request.source)
        }

        var byID: [WallpaperID: Wallpaper] = [:]
        var hasInvalidRecords = payload.hadUnreadableRecords
        for record in payload.records {
            guard let date = WallpaperDate(bingDate: record.enddate), request.includes(date),
                  let imageID = BingImageEndpoint.imageID(from: record.urlbase) else {
                hasInvalidRecords = true
                continue
            }

            let id = WallpaperID(date: date)
            if byID[id] == nil {
                byID[id] = Wallpaper(id: id, imageID: imageID, title: record.title, copyright: record.copyright)
            }
        }

        if byID.isEmpty && hasInvalidRecords {
            throw CatalogError.invalidPayload(request.source)
        }

        return CatalogSnapshot(
            wallpapers: byID.values.sorted { $0.id.date > $1.id.date },
            fetchedAt: fetchedAt,
            hasInvalidRecords: hasInvalidRecords
        )
    }
}

final class RestrictedRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    let allows: @Sendable (URL) -> Bool

    init(allows: @escaping @Sendable (URL) -> Bool) {
        self.allows = allows
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(allows) == true ? request : nil)
    }
}

private struct CatalogPayload: Decodable {
    let records: [FeedRecord]
    let hadUnreadableRecords: Bool

    private enum CodingKeys: CodingKey { case images }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var images = try container.nestedUnkeyedContainer(forKey: .images)
        var records: [FeedRecord] = []
        var hadUnreadableRecords = false
        while !images.isAtEnd {
            let record = try images.superDecoder()
            if let fields = try? FeedRecord(from: record) {
                records.append(fields)
            } else {
                hadUnreadableRecords = true
            }
        }
        self.records = records
        self.hadUnreadableRecords = hadUnreadableRecords
    }
}

private struct FeedRecord: Decodable {
    let enddate: String
    let urlbase: String
    let title: String?
    let copyright: String?

    private enum CodingKeys: CodingKey { case enddate, urlbase, title, copyright }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        enddate = try fields.decode(String.self, forKey: .enddate)
        urlbase = try fields.decode(String.self, forKey: .urlbase)
        title = try? fields.decode(String.self, forKey: .title)
        copyright = try? fields.decode(String.self, forKey: .copyright)
    }
}
