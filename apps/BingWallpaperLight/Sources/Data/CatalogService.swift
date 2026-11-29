import Foundation
import OSLog

struct CatalogService: WallpaperCatalog {
    private let sources: CatalogSources
    private let cache: WallpaperCache
    private let now: @Sendable () -> Date
    private let requests = SharedRequests<CatalogRequest, CatalogRead>()
    private let logger = Logger(subsystem: "BingWallpaperLight", category: "catalog")

    init(
        cache: WallpaperCache = WallpaperCache(),
        session: URLSession = CatalogSources.makeSession(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.sources = CatalogSources(session: session)
        self.cache = cache
        self.now = now
    }

    func latest() async throws -> CatalogPage {
        let today = WallpaperDate.inChina(containing: now())
        let result = try await read(.recent)
        if case .failed(let error) = result {
            throw error
        }

        let wallpapers = result.wallpapers.filter { $0.id.date <= today }
        let days = recentDays(for: wallpapers)
        let present = Set(wallpapers.map(\.id.date))
        let missing = days.filter { !present.contains($0) }
        let status: CatalogPage.Status
        if !result.isLive {
            status = .stale
        } else if result.issue != nil || !missing.isEmpty {
            status = .partial
        } else {
            status = .fresh
        }

        return CatalogPage(
            wallpapers: wallpapers, status: status, missingDates: missing, issues: [result.issue].compactMap { $0 }
        )
    }

    func history(year: Int, month: Int) async throws -> CatalogPage {
        try Task.checkCancellation()
        guard let first = WallpaperDate(year: year, month: month, day: 1) else {
            throw CatalogError.invalidMonth(year: year, month: month)
        }

        let today = WallpaperDate.inChina(containing: now())
        let days = (1...31).compactMap { WallpaperDate(year: year, month: month, day: $0) }
        guard first <= today else {
            return CatalogPage(wallpapers: [], status: .fresh, missingDates: [], issues: [], unpublishedDates: days)
        }

        let request = CatalogRequest.month(year: year, month: month)
        async let archived = read(request)
        async let official = recentForHistory(days: days, today: today)
        let (archive, recent) = try await (archived, official)

        let archivedWallpapers = archive.wallpapers.filter { $0.id.date <= today }
        let recentWallpapers = (recent?.wallpapers ?? []).filter {
            request.includes($0.id.date) && $0.id.date <= today
        }
        var byID: [WallpaperID: Wallpaper] = [:]
        for wallpaper in archivedWallpapers + recentWallpapers {
            byID[wallpaper.id] = wallpaper
        }
        let wallpapers = byID.values.sorted { $0.id.date > $1.id.date }
        if wallpapers.isEmpty, case .failed(let error) = archive {
            throw error
        }

        let publicationLimit = publicationDay(today: today, recent: recent, wallpapers: wallpapers)
        let present = Set(wallpapers.map(\.id.date))
        let missing = days.filter { $0 <= publicationLimit && !present.contains($0) }
        let archiveIDs = Set(archivedWallpapers.map(\.id))
        let usesCachedRecent = recent?.isLive == false && recentWallpapers.contains { !archiveIDs.contains($0.id) }

        let status: CatalogPage.Status
        if case .cached = archive, recent?.isLive != true || recentWallpapers.isEmpty {
            status = .stale
        } else if archive.issue != nil || !missing.isEmpty || usesCachedRecent {
            status = .partial
        } else {
            status = .fresh
        }

        var issues = [archive.issue].compactMap { $0 }
        if let issue = recent?.issue, !missing.isEmpty || usesCachedRecent {
            issues.append(issue)
        }

        return CatalogPage(
            wallpapers: wallpapers, status: status, missingDates: missing, issues: issues,
            unpublishedDates: days.filter { $0 > publicationLimit }
        )
    }

    private func read(_ request: CatalogRequest) async throws -> CatalogRead {
        try await requests.value(for: request) {
            do {
                let fetched = try await sources.fetch(request, fetchedAt: now())
                try Task.checkCancellation()
                let today = WallpaperDate.inChina(containing: fetched.fetchedAt)
                let snapshot = CatalogSnapshot(
                    wallpapers: fetched.wallpapers.filter { $0.id.date <= today },
                    fetchedAt: fetched.fetchedAt, hasInvalidRecords: fetched.hasInvalidRecords
                )

                if !snapshot.wallpapers.isEmpty && !snapshot.hasInvalidRecords {
                    do {
                        try await cache.storeCatalog(snapshot, for: request)
                    } catch {
                        logger.error("Could not persist the \(request.source.rawValue, privacy: .public) catalog cache.")
                    }
                }

                return .live(snapshot, request.source)
            } catch let error as CatalogError {
                try Task.checkCancellation()
                logger.error("Could not refresh the \(request.source.rawValue, privacy: .public) catalog.")
                if let snapshot = await cache.catalog(for: request) {
                    return .cached(snapshot, error)
                }
                return .failed(error)
            }
        }
    }

    private func recentForHistory(days: [WallpaperDate], today: WallpaperDate) async throws -> CatalogRead? {
        if let cutoff = today.addingDays(-7), days.contains(where: { (cutoff...today).contains($0) }) {
            return try await read(.recent)
        }
        return await cache.catalog(for: .recent).map { .cached($0, nil) }
    }

    private func recentDays(for wallpapers: [Wallpaper]) -> [WallpaperDate] {
        guard let newest = wallpapers.first?.id.date, let oldest = wallpapers.last?.id.date else { return [] }
        return (0..<8).compactMap { newest.addingDays(-$0) }.filter { $0 >= oldest }.reversed()
    }

    private func publicationDay(today: WallpaperDate, recent: CatalogRead?, wallpapers: [Wallpaper]) -> WallpaperDate {
        guard case .live(let snapshot, _) = recent, !snapshot.hasInvalidRecords,
              let newest = snapshot.wallpapers.first(where: { $0.id.date <= today })?.id.date else {
            return today
        }
        return max(newest, wallpapers.first?.id.date ?? newest)
    }
}

private enum CatalogRead: Sendable {
    case live(CatalogSnapshot, CatalogSource)
    case cached(CatalogSnapshot, CatalogError?)
    case failed(CatalogError)

    var isLive: Bool {
        if case .live = self { return true }
        return false
    }

    var wallpapers: [Wallpaper] {
        switch self {
        case .live(let snapshot, _), .cached(let snapshot, _): return snapshot.wallpapers
        case .failed: return []
        }
    }

    var issue: CatalogError? {
        switch self {
        case .live(let snapshot, let source): return snapshot.hasInvalidRecords ? .invalidPayload(source) : nil
        case .cached(_, let issue): return issue
        case .failed(let issue): return issue
        }
    }
}
