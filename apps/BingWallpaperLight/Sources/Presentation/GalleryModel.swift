import Foundation
import ImageIO
import Observation

struct GalleryMonth: Equatable, Comparable {
    static let archiveStart = GalleryMonth(year: 2016, month: 3)

    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    init(date: WallpaperDate) {
        self.init(year: date.year, month: date.month)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

enum GalleryScope: Equatable {
    case latest
    case history(GalleryMonth)
}

enum GalleryLoad: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}

struct GalleryPicture: Sendable {
    let asset: WallpaperAsset
    let pixels: CGImage

    static func load(
        _ wallpaper: Wallpaper,
        from provider: any WallpaperImageProvider,
        thumbnailSize: Int? = nil
    ) async throws -> GalleryPicture {
        let variant: WallpaperVariant = thumbnailSize == nil ? .browse : .thumbnail
        let asset = try await provider.asset(for: wallpaper, variant: variant)
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithURL(asset.localURL as CFURL, nil) else {
            throw WallpaperImageError.invalidJPEG
        }

        let options = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let pixels: CGImage?
        if let thumbnailSize {
            var thumbnailOptions: [CFString: Any] = options
            thumbnailOptions[kCGImageSourceCreateThumbnailFromImageAlways] = true
            thumbnailOptions[kCGImageSourceThumbnailMaxPixelSize] = thumbnailSize
            pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
        } else {
            pixels = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
        }

        try Task.checkCancellation()
        guard let pixels else { throw WallpaperImageError.invalidJPEG }
        return GalleryPicture(asset: asset, pixels: pixels)
    }
}

@MainActor
@Observable
final class GalleryModel {
    private(set) var scope: GalleryScope = .latest
    private(set) var historyMonth: GalleryMonth
    private(set) var page: CatalogPage?
    private(set) var selectedWallpaper: Wallpaper?
    private(set) var catalogLoad: GalleryLoad = .idle
    private(set) var pictureLoad: GalleryLoad = .idle
    private(set) var picture: GalleryPicture?

    private struct OperationKey: Hashable {
        let id: WallpaperID
        let imageID: String
        let operation: GalleryOperation

        init(_ operation: GalleryOperation, for wallpaper: Wallpaper) {
            id = wallpaper.id
            imageID = wallpaper.imageID
            self.operation = operation
        }
    }

    private var operationStates: [OperationKey: GalleryOperationState] = [:]
    @ObservationIgnored private let catalog: any WallpaperCatalog
    @ObservationIgnored private let images: any WallpaperImageProvider
    @ObservationIgnored private let actions: (any WallpaperActions)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var catalogTask: Task<Void, Never>?
    @ObservationIgnored private var pictureTask: Task<Void, Never>?
    @ObservationIgnored private var catalogRequest: UUID?
    @ObservationIgnored private var pictureRequest: UUID?

    init(
        catalog: any WallpaperCatalog,
        images: any WallpaperImageProvider,
        actions: (any WallpaperActions)? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.catalog = catalog
        self.images = images
        self.actions = actions
        self.now = now
        historyMonth = GalleryMonth(date: WallpaperDate.inChina(containing: now()))
    }

    var currentMonth: GalleryMonth { GalleryMonth(date: today) }
    var today: WallpaperDate { WallpaperDate.inChina(containing: now()) }

    @discardableResult
    func start() -> Task<Void, Never>? {
        if catalogLoad == .idle {
            return reloadCatalog()
        }
        if pictureLoad == .idle, let selectedWallpaper {
            return loadPicture(for: selectedWallpaper)
        }
        return nil
    }

    func stopBrowsing() {
        catalogTask?.cancel()
        catalogTask = nil
        catalogRequest = nil
        pictureTask?.cancel()
        pictureTask = nil
        pictureRequest = nil
        if catalogLoad == .loading { catalogLoad = .idle }
        if pictureLoad == .loading { pictureLoad = .idle }
    }

    @discardableResult
    func showLatest() -> Task<Void, Never>? {
        show(.latest)
    }

    @discardableResult
    func showHistory() -> Task<Void, Never>? {
        show(.history(historyMonth))
    }

    func changeHistoryYear(_ year: Int) {
        guard let months = historyMonths(in: year), let first = months.first, let last = months.last else { return }
        changeHistoryMonth(to: GalleryMonth(year: year, month: min(max(historyMonth.month, first), last)))
    }

    func historyMonths(in year: Int) -> ClosedRange<Int>? {
        let start = GalleryMonth.archiveStart
        let end = currentMonth
        guard (start.year...end.year).contains(year) else { return nil }
        let first = year == start.year ? start.month : 1
        let last = year == end.year ? end.month : 12
        return first...last
    }

    @discardableResult
    func changeHistoryMonth(to month: GalleryMonth) -> Task<Void, Never>? {
        guard let months = historyMonths(in: month.year), months.contains(month.month) else { return nil }
        historyMonth = month
        return show(.history(month))
    }

    @discardableResult
    func reloadCatalog() -> Task<Void, Never> {
        catalogTask?.cancel()
        let request = UUID()
        catalogRequest = request
        catalogLoad = .loading
        let requestedScope = scope

        let task = Task { [weak self, catalog] in
            do {
                let page: CatalogPage
                switch requestedScope {
                case .latest:
                    page = try await catalog.latest()
                case .history(let month):
                    page = try await catalog.history(year: month.year, month: month.month)
                }
                guard let self, !Task.isCancelled, self.catalogRequest == request else { return }
                self.receive(page)
            } catch {
                guard let self, !Task.isCancelled, self.catalogRequest == request else { return }
                self.catalogLoad = .failed(error.localizedDescription)
            }
        }
        catalogTask = task
        return task
    }

    @discardableResult
    func select(_ id: WallpaperID) -> Task<Void, Never>? {
        guard let choice = page?.wallpapers.first(where: { $0.id == id }) else { return nil }
        return choose(choice)
    }

    @discardableResult
    func retryPicture() -> Task<Void, Never>? {
        guard let selectedWallpaper else { return nil }
        return loadPicture(for: selectedWallpaper)
    }

    func thumbnail(for wallpaper: Wallpaper) async -> CGImage? {
        try? await GalleryPicture.load(wallpaper, from: images, thumbnailSize: 144).pixels
    }

    func operationState(_ operation: GalleryOperation) -> GalleryOperationState {
        guard let selectedWallpaper else { return .idle }
        return operationStates[OperationKey(operation, for: selectedWallpaper)] ?? .idle
    }

    var canApply: Bool { actions != nil && selectedWallpaper != nil && operationState(.apply) != .inProgress }
    var canDownload: Bool { actions != nil && selectedWallpaper != nil && operationState(.download) != .inProgress }
    var canReveal: Bool { actions != nil && selectedReceipt != nil && operationState(.reveal) != .inProgress }

    @discardableResult
    func apply(to target: DisplayTarget?, displayName: String?) -> Task<Void, Never>? {
        guard let actions, let wallpaper = selectedWallpaper, canApply else { return nil }
        guard let target else {
            operationStates[OperationKey(.apply, for: wallpaper)] = .failed("所选显示器已不可用，请重新选择。")
            return nil
        }
        return perform(.apply, for: wallpaper) {
            try await actions.apply(wallpaper, target: target)
            return .applied(displayName: displayName ?? "目标显示器")
        }
    }

    @discardableResult
    func download() -> Task<Void, Never>? {
        guard let actions, let wallpaper = selectedWallpaper, canDownload else { return nil }
        return perform(.download, for: wallpaper) {
            .downloaded(try await actions.download(wallpaper))
        }
    }

    @discardableResult
    func reveal() -> Task<Void, Never>? {
        guard let actions, let wallpaper = selectedWallpaper, let receipt = selectedReceipt, canReveal else { return nil }
        return perform(.reveal, for: wallpaper) {
            try await actions.reveal(receipt: receipt)
            return .revealed
        }
    }

    var selectedReceipt: ArchiveReceipt? {
        if case .downloaded(let receipt) = operationState(.download) { return receipt }
        return nil
    }

    private func show(_ requestedScope: GalleryScope) -> Task<Void, Never>? {
        guard requestedScope != scope else { return start() }
        scope = requestedScope
        page = nil
        clearPicture()
        selectedWallpaper = nil
        return reloadCatalog()
    }

    private func receive(_ page: CatalogPage) {
        self.page = page
        catalogLoad = .ready
        let choice = page.wallpapers.first { $0.id == selectedWallpaper?.id } ?? page.wallpapers.first
        choose(choice)
    }

    @discardableResult
    private func choose(_ wallpaper: Wallpaper?) -> Task<Void, Never>? {
        let retainsPhoto = wallpaper?.id == selectedWallpaper?.id && wallpaper?.imageID == selectedWallpaper?.imageID
        selectedWallpaper = wallpaper
        if retainsPhoto && pictureLoad != .idle { return pictureTask }
        guard let wallpaper else {
            clearPicture()
            return nil
        }
        return loadPicture(for: wallpaper)
    }

    private func clearPicture() {
        pictureTask?.cancel()
        pictureTask = nil
        pictureRequest = nil
        picture = nil
        pictureLoad = .idle
    }

    private func loadPicture(for wallpaper: Wallpaper) -> Task<Void, Never> {
        pictureTask?.cancel()
        let request = UUID()
        pictureRequest = request
        picture = nil
        pictureLoad = .loading

        let task = Task { [weak self, images] in
            do {
                let picture = try await GalleryPicture.load(wallpaper, from: images)
                guard let self, !Task.isCancelled, self.pictureRequest == request else { return }
                self.picture = picture
                self.pictureLoad = .ready
            } catch {
                guard let self, !Task.isCancelled, self.pictureRequest == request else { return }
                self.pictureLoad = .failed(error.localizedDescription)
            }
        }
        pictureTask = task
        return task
    }

    private func perform(
        _ operation: GalleryOperation,
        for wallpaper: Wallpaper,
        using work: @escaping @MainActor () async throws -> GalleryOperationState
    ) -> Task<Void, Never> {
        let key = OperationKey(operation, for: wallpaper)
        operationStates[key] = .inProgress
        return Task { [weak self] in
            let state: GalleryOperationState
            do {
                state = try await work()
            } catch is CancellationError {
                state = .cancelled
            } catch {
                state = .failed(error.localizedDescription)
            }
            self?.operationStates[key] = state
        }
    }
}
