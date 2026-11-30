import AppKit
import ImageIO
import XCTest
@testable import BingWallpaperLight

final class GalleryModelTests: XCTestCase {
    private static let newest = wallpaper("20261128", imageID: "OHR.VltavaPrague_ZH-CN9898139716")
    private static let previous = wallpaper("20261127", imageID: "OHR.FaceCanyon_ZH-CN9505064248")
    private static let october = wallpaper("20261031", imageID: "OHR.FrankfurtHalloween_ZH-CN5998782698")
    private static let september = wallpaper("20260929", imageID: "OHR.SeptemberTest_ZH-CN1")

    @MainActor
    func testStartsAtLatestAndLoadsBrowsingAsset() async throws {
        let newest = Self.newest
        let previous = Self.previous
        let image = try makeImageFile()
        let catalog = TestCatalog(latestResult: { Self.page([newest, previous]) })
        let model = makeModel(catalog: catalog, images: imageProvider(for: image))

        await model.start()?.value
        await model.select(newest.id)?.value

        XCTAssertEqual(model.scope, .latest)
        XCTAssertEqual(model.selectedWallpaper, newest)
        XCTAssertEqual(model.catalogLoad, .ready)
        XCTAssertEqual(model.pictureLoad, .ready)
        XCTAssertEqual(model.picture?.asset.imageID, newest.imageID)
        XCTAssertEqual(model.picture?.asset.variant, .browse)
    }

    @MainActor
    func testGalleryRequestsBrowseForSelectedImageAndThumbnailForHistoryRow() async throws {
        let wallpaper = Self.newest
        let file = try makeImageFile()
        let variants = GalleryVariantLog()
        let images = TestImages { item, variant in
            await variants.record(variant)
            return Self.asset(file, item, variant)
        }
        let model = makeModel(catalog: TestCatalog(latestResult: { Self.page([wallpaper]) }), images: images)

        await model.start()?.value
        await model.select(wallpaper.id)?.value
        let thumbnail = await model.thumbnail(for: wallpaper)
        let requests = await variants.requests

        XCTAssertNotNil(thumbnail)
        XCTAssertEqual(model.picture?.asset.variant, .browse)
        XCTAssertEqual(requests, [.browse, .thumbnail])
    }

    @MainActor
    func testHistoryShowsSelectedMonthAndPartialOrStaleStatus() async throws {
        let october = Self.october
        let september = Self.september
        let October = GalleryMonth(year: 2026, month: 10)
        let September = GalleryMonth(year: 2026, month: 9)
        let catalog = TestCatalog(historyResult: { _, month in
            switch month {
            case 10: return Self.page([october], status: .partial, missing: [WallpaperDate(bingDate: "20261030")!])
            case 9: return Self.page([september], status: .stale)
            default: return Self.page([])
            }
        })
        let model = makeModel(catalog: catalog, images: imageProvider(for: try makeImageFile()))

        await model.changeHistoryMonth(to: October)?.value
        XCTAssertEqual(model.scope, .history(October))
        XCTAssertEqual(model.historyMonth, October)
        XCTAssertEqual(model.selectedWallpaper, october)
        XCTAssertEqual(model.page?.status, .partial)
        XCTAssertEqual(model.page?.missingDates.first?.isoDate, "2026-10-30")

        await model.changeHistoryMonth(to: September)?.value
        XCTAssertEqual(model.selectedWallpaper, september)
        XCTAssertEqual(model.page?.status, .stale)
        XCTAssertNil(model.changeHistoryMonth(to: GalleryMonth(year: 2026, month: 12)))
        XCTAssertEqual(model.historyMonths(in: 2026), 1...11)
    }

    @MainActor
    func testEmptyHistoryClearsSelectionAndBrowseErrorCanRetry() async throws {
        let newest = Self.newest
        let attempts = TestAttempts()
        let catalog = TestCatalog(latestResult: {
            if await attempts.next() == 1 { throw FixtureError.catalog }
            return Self.page([newest])
        }, historyResult: { _, _ in Self.page([]) })
        let model = makeModel(catalog: catalog, images: imageProvider(for: try makeImageFile()))

        await model.start()?.value
        XCTAssertEqual(model.catalogLoad, .failed("目录读取失败。"))
        XCTAssertNil(model.page)
        await model.reloadCatalog().value
        XCTAssertEqual(model.selectedWallpaper, newest)

        await model.showHistory()?.value
        XCTAssertEqual(model.catalogLoad, .ready)
        XCTAssertEqual(model.page?.wallpapers, [])
        XCTAssertNil(model.selectedWallpaper)
        XCTAssertNil(model.picture)
        XCTAssertEqual(model.pictureLoad, .idle)
    }

    @MainActor
    func testLateMonthResponseCannotReplaceCurrentMonth() async throws {
        let october = Self.october
        let september = Self.september
        let gate = TestGate()
        let catalog = TestCatalog(historyResult: { _, month in
            if month == 10 {
                await gate.wait()
                return Self.page([october])
            }
            return Self.page([september])
        })
        let model = makeModel(catalog: catalog, images: imageProvider(for: try makeImageFile()))
        let late = try XCTUnwrap(model.changeHistoryMonth(to: GalleryMonth(year: 2026, month: 10)))
        await gate.waitUntilEntered()

        await model.changeHistoryMonth(to: GalleryMonth(year: 2026, month: 9))?.value
        await gate.open()
        await late.value

        XCTAssertEqual(model.historyMonth.month, 9)
        XCTAssertEqual(model.selectedWallpaper, september)
        XCTAssertEqual(model.page?.wallpapers, [september])
    }

    @MainActor
    func testLateImageCannotReplaceCurrentSelectionAndRetryKeepsDate() async throws {
        let newest = Self.newest
        let previous = Self.previous
        let image = try makeImageFile()
        let gate = TestGate()
        let attempts = TestAttempts()
        let catalog = TestCatalog(latestResult: { Self.page([newest, previous]) })
        let images = TestImages { wallpaper, variant in
            if wallpaper.id == newest.id {
                await gate.wait()
            } else if await attempts.next() == 1 {
                throw FixtureError.image
            }
            return Self.asset(image, wallpaper, variant)
        }
        let model = makeModel(catalog: catalog, images: images)
        await model.start()?.value
        let outdated = try XCTUnwrap(model.select(newest.id))
        await gate.waitUntilEntered()

        await model.select(previous.id)?.value
        XCTAssertEqual(model.pictureLoad, .failed("图片读取失败。"))
        XCTAssertNil(model.picture)
        await model.retryPicture()?.value
        await gate.open()
        await outdated.value

        XCTAssertEqual(model.selectedWallpaper, previous)
        XCTAssertEqual(model.picture?.asset.imageID, previous.imageID)
        XCTAssertEqual(model.pictureLoad, .ready)
    }

    @MainActor
    func testRefreshingCatalogPreservesSelectedDateAndReloadsUpdatedImage() async throws {
        let newest = Self.newest
        let previous = Self.previous
        let updated = Self.wallpaper("20261127", imageID: "OHR.UpdatedTest_ZH-CN5")
        let attempts = TestAttempts()
        let catalog = TestCatalog(latestResult: {
            if await attempts.next() == 1 { return Self.page([newest, previous]) }
            return Self.page([newest, updated])
        })
        let model = makeModel(catalog: catalog, images: imageProvider(for: try makeImageFile()))
        await model.start()?.value
        await model.select(previous.id)?.value

        await model.reloadCatalog().value
        await model.select(updated.id)?.value

        XCTAssertEqual(model.selectedWallpaper, updated)
        XCTAssertEqual(model.picture?.asset.imageID, updated.imageID)
    }

    @MainActor
    func testSystemOperationsStayDisabledWithoutInjection() async throws {
        let newest = Self.newest
        let model = makeModel(
            catalog: TestCatalog(latestResult: { Self.page([newest]) }),
            images: imageProvider(for: try makeImageFile())
        )
        await model.start()?.value

        XCTAssertFalse(model.canApply)
        XCTAssertFalse(model.canDownload)
        XCTAssertFalse(model.canReveal)
        XCTAssertNil(model.apply(to: DisplayTarget(displayID: 7, persistentID: UUID()), displayName: "内建显示器"))
        XCTAssertNil(model.download())
        XCTAssertNil(model.reveal())
    }

    @MainActor
    func testOperationsKeepInitialSelectionAndScreenAndReportIndependently() async throws {
        let newest = Self.newest
        let previous = Self.previous
        let output = URL(fileURLWithPath: "/tmp/Bing-2026-11-28-zh-CN.jpg")
        let gate = TestGate()
        let actions = TestActions(applyGate: gate, output: output)
        let catalog = TestCatalog(latestResult: { Self.page([newest, previous]) })
        let model = makeModel(catalog: catalog, images: imageProvider(for: try makeImageFile()), actions: actions)
        await model.start()?.value

        let target = DisplayTarget(displayID: 37, persistentID: UUID())
        let apply = try XCTUnwrap(model.apply(to: target, displayName: "外接显示器"))
        await gate.waitUntilEntered()
        XCTAssertEqual(model.operationState(.apply), .inProgress)
        XCTAssertNil(model.apply(to: target, displayName: "外接显示器"))

        await model.download()?.value
        let receipt = try XCTUnwrap(model.selectedReceipt)
        XCTAssertEqual(receipt, ArchiveReceipt(wallpaperID: newest.id, fileURL: output, disposition: .saved))
        XCTAssertEqual(model.operationState(.apply), .inProgress)

        await model.select(previous.id)?.value
        XCTAssertEqual(model.operationState(.apply), .idle)
        XCTAssertEqual(model.operationState(.download), .idle)
        XCTAssertFalse(model.canReveal)

        await gate.open()
        await apply.value
        XCTAssertEqual(actions.appliedWallpaper, newest)
        XCTAssertEqual(actions.appliedTarget, target)
        XCTAssertEqual(model.operationState(.apply), .idle)

        await model.select(newest.id)?.value
        XCTAssertEqual(model.operationState(.apply), .failed("桌面操作失败。"))
        XCTAssertEqual(model.selectedReceipt, receipt)
        await model.reveal()?.value
        XCTAssertEqual(actions.revealedReceipt, receipt)
    }

    @MainActor
    func testInjectedActionsReportSuccessReuseAndCancelledFolderChoice() async throws {
        let newest = Self.newest
        let fileURL = URL(fileURLWithPath: "/tmp/Bing-2026-11-28-zh-CN.jpg")
        let gate = TestGate()
        await gate.open()
        let actions = TestActions(applyGate: gate, output: fileURL, applyError: nil, disposition: .reused)
        let model = makeModel(
            catalog: TestCatalog(latestResult: { Self.page([newest]) }),
            images: imageProvider(for: try makeImageFile()), actions: actions
        )
        await model.start()?.value

        XCTAssertTrue(model.canApply)
        XCTAssertTrue(model.canDownload)
        XCTAssertFalse(model.canReveal)

        await model.apply(to: DisplayTarget(displayID: 8, persistentID: UUID()), displayName: "外接显示器")?.value
        XCTAssertEqual(model.operationState(.apply), .applied(displayName: "外接显示器"))
        await model.download()?.value
        let receipt = try XCTUnwrap(model.selectedReceipt)
        XCTAssertEqual(receipt.disposition, .reused)
        XCTAssertTrue(model.canReveal)
        await model.reveal()?.value
        XCTAssertEqual(model.operationState(.reveal), .revealed)
        XCTAssertEqual(actions.revealedReceipt, receipt)

        actions.cancelDownload = true
        await model.download()?.value
        XCTAssertEqual(model.operationState(.download), .cancelled)
        XCTAssertEqual(model.operationState(.apply), .applied(displayName: "外接显示器"))
        XCTAssertTrue(model.canDownload)
    }

    @MainActor
    func testFullscreenWindowUsesSelectedDisplayAndEscapeRestoresFocus() async throws {
        guard let screen = NSScreen.screens.first else { throw XCTSkip("No WindowServer display is available.") }
        let owner = NSWindow(
            contentRect: CGRect(x: 30, y: 30, width: 400, height: 300),
            styleMask: [.titled, .closable], backing: .buffered, defer: false, screen: screen
        )
        owner.isReleasedWhenClosed = false
        let focus = FocusView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        owner.contentView = focus
        owner.orderFront(nil)
        owner.makeFirstResponder(focus)
        defer { owner.close() }

        let context = DisplayContext()
        context.window = owner
        let ownerDisplay = try XCTUnwrap(context.capture())
        if let otherDisplay = context.options.first(where: { $0.id != ownerDisplay.id }) {
            XCTAssertTrue(context.select(otherDisplay.id))
        }
        let target = try XCTUnwrap(context.capture()?.target)
        let expectedScreen = try XCTUnwrap(target.resolve())
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(makeImageFile() as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let controller = FullscreenPreviewController()
        defer { controller.dismiss(restoreFocus: false) }
        var didDismiss = false
        let previousWallpaper = NSWorkspace.shared.desktopImageURL(for: expectedScreen)

        try controller.present(image, on: target, returningTo: owner) { didDismiss = true }
        let preview = try XCTUnwrap(NSApp.windows.first {
            $0.identifier?.rawValue == "BingWallpaperLight.fullscreenPreview" && $0.isVisible
        })
        XCTAssertTrue(controller.isPresenting)
        XCTAssertEqual(preview.frame, expectedScreen.frame)
        XCTAssertTrue(preview.canBecomeKey)
        XCTAssertFalse(preview.styleMask.contains(.titled))

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: preview.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        preview.sendEvent(escape)

        XCTAssertFalse(controller.isPresenting)
        XCTAssertTrue(didDismiss)
        XCTAssertTrue(owner.firstResponder === focus)
        XCTAssertEqual(NSWorkspace.shared.desktopImageURL(for: expectedScreen), previousWallpaper)
    }

    @MainActor
    private func makeModel(
        catalog: TestCatalog,
        images: TestImages,
        actions: TestActions? = nil
    ) -> GalleryModel {
        let now = ISO8601DateFormatter().date(from: "2026-11-29T02:00:00Z")!
        return GalleryModel(catalog: catalog, images: images, actions: actions, now: { now })
    }

    private func imageProvider(for file: URL) -> TestImages {
        TestImages { Self.asset(file, $0, $1) }
    }

    private func makeImageFile() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        return file
    }

    private static func wallpaper(_ date: String, imageID: String) -> Wallpaper {
        Wallpaper(id: WallpaperID(date: WallpaperDate(bingDate: date)!), imageID: imageID, title: nil, copyright: nil)
    }

    fileprivate static func page(
        _ wallpapers: [Wallpaper], status: CatalogPage.Status = .fresh, missing: [WallpaperDate] = []
    ) -> CatalogPage {
        CatalogPage(wallpapers: wallpapers, status: status, missingDates: missing, issues: [])
    }

    private static func asset(_ file: URL, _ wallpaper: Wallpaper, _ variant: WallpaperVariant) -> WallpaperAsset {
        WallpaperAsset(
            localURL: file, imageID: wallpaper.imageID, variant: variant,
            dimensions: PixelDimensions(width: 32, height: 18)
        )
    }
}

private struct TestCatalog: WallpaperCatalog {
    var latestResult: @Sendable () async throws -> CatalogPage = { GalleryModelTests.page([]) }
    var historyResult: @Sendable (Int, Int) async throws -> CatalogPage = { _, _ in GalleryModelTests.page([]) }

    func latest() async throws -> CatalogPage { try await latestResult() }
    func history(year: Int, month: Int) async throws -> CatalogPage { try await historyResult(year, month) }
}

private struct TestImages: WallpaperImageProvider {
    let load: @Sendable (Wallpaper, WallpaperVariant) async throws -> WallpaperAsset

    func asset(for wallpaper: Wallpaper, variant: WallpaperVariant) async throws -> WallpaperAsset {
        try await load(wallpaper, variant)
    }
}

private actor GalleryVariantLog {
    private(set) var requests: [WallpaperVariant] = []

    func record(_ variant: WallpaperVariant) {
        requests.append(variant)
    }
}

private actor TestAttempts {
    private var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}

actor TestGate {
    private var firstEntry: [CheckedContinuation<Void, Never>] = []
    private var suspended: [CheckedContinuation<Void, Never>] = []
    private var entered = false
    private var opened = false

    func wait() async {
        entered = true
        for listener in firstEntry { listener.resume() }
        firstEntry = []
        guard !opened else { return }
        await withCheckedContinuation { suspended.append($0) }
    }

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { firstEntry.append($0) }
    }

    func open() {
        opened = true
        for caller in suspended { caller.resume() }
        suspended = []
    }
}

private enum FixtureError: LocalizedError {
    case catalog, image, apply

    var errorDescription: String? {
        switch self {
        case .catalog: return "目录读取失败。"
        case .image: return "图片读取失败。"
        case .apply: return "桌面操作失败。"
        }
    }
}

@MainActor
private final class TestActions: WallpaperActions {
    let applyGate: TestGate
    let output: URL
    let applyError: FixtureError?
    let disposition: ArchiveReceipt.Disposition
    var cancelDownload = false
    private(set) var appliedWallpaper: Wallpaper?
    private(set) var appliedTarget: DisplayTarget?
    private(set) var revealedReceipt: ArchiveReceipt?

    init(
        applyGate: TestGate, output: URL,
        applyError: FixtureError? = .apply, disposition: ArchiveReceipt.Disposition = .saved
    ) {
        self.applyGate = applyGate
        self.output = output
        self.applyError = applyError
        self.disposition = disposition
    }

    func apply(_ wallpaper: Wallpaper, target: DisplayTarget) async throws {
        appliedWallpaper = wallpaper
        appliedTarget = target
        await applyGate.wait()
        if let applyError { throw applyError }
    }

    func download(_ wallpaper: Wallpaper) async throws -> ArchiveReceipt {
        if cancelDownload { throw CancellationError() }
        return ArchiveReceipt(wallpaperID: wallpaper.id, fileURL: output, disposition: disposition)
    }

    func reveal(receipt: ArchiveReceipt) async throws {
        revealedReceipt = receipt
    }
}

private final class FocusView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
