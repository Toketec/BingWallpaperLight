import AppKit
import XCTest
@testable import BingWallpaperLight

final class DisplayContextTests: XCTestCase {
    @MainActor
    func testDefaultFollowsWindowUntilUserSelectsADisplay() async {
        let context = DisplayContext()
        let first = option(displayID: 1)
        let second = option(displayID: 2)
        let screens = [first, second]

        context.update(options: screens, windowDisplayID: nil)
        XCTAssertNil(context.selection)
        context.update(options: screens, windowDisplayID: first.id)
        XCTAssertEqual(context.selection?.id, first.id)
        context.update(options: screens, windowDisplayID: second.id)
        XCTAssertEqual(context.selection?.id, second.id)

        XCTAssertTrue(context.select(second.id))
        context.update(options: screens, windowDisplayID: first.id)
        XCTAssertTrue(context.hasExplicitSelection)
        XCTAssertEqual(context.selection?.id, second.id)
    }

    @MainActor
    func testDisconnectDoesNotSelectAScreenWithAReusedRuntimeID() async {
        let context = DisplayContext()
        let original = option(displayID: 2)
        let replacement = option(displayID: 2)
        let reconnected = option(displayID: 9, uuid: original.id)

        context.update(options: [original], windowDisplayID: original.id)
        XCTAssertTrue(context.select(original.id))
        context.update(options: [replacement], windowDisplayID: replacement.id)
        XCTAssertNil(context.selection)
        XCTAssertTrue(context.selectedDisplayIsUnavailable)
        XCTAssertFalse(context.select(original.id))

        context.update(options: [replacement, reconnected], windowDisplayID: replacement.id)
        XCTAssertEqual(context.selection?.target, reconnected.target)
        XCTAssertFalse(context.selectedDisplayIsUnavailable)
    }

    @MainActor
    func testSameDisplayNamesAreDistinguishedByArrangement() async {
        let context = DisplayContext()
        let left = option(displayID: 1, frame: CGRect(x: -120, y: 30, width: 120, height: 80))
        let right = option(displayID: 2, frame: CGRect(x: 0, y: -10, width: 80, height: 120))

        context.update(options: [right, left], windowDisplayID: left.id)

        XCTAssertEqual(context.options.map(\.id), [left.id, right.id])
        XCTAssertEqual(context.options.map(\.name), ["显示器 1", "显示器 2"])
    }

    func testMirroredScreensResolveToTheSameRepresentative() {
        let sources: [CGDirectDisplayID: CGDirectDisplayID] = [22: 21]
        let hardware: [CGDirectDisplayID: CGDirectDisplayID] = [21: 20]
        let ids: [CGDirectDisplayID] = [20, 21, 22, 23]
        let representatives = ids.map { id in
            DisplayTopology.representativeID(for: id, mirrors: { sources[$0] ?? 0 },
                                             hardwarePrimary: { hardware[$0] ?? $0 })
        }
        XCTAssertEqual(representatives, [20, 20, 20, 23])
    }

    func testArrangementPreservesPortraitAspectAndNegativeCoordinates() throws {
        let landscape = UUID()
        let portrait = UUID()
        let frames = DisplayMapLayout.frames(for: [
            landscape: CGRect(x: -200, y: 0, width: 200, height: 100),
            portrait: CGRect(x: 0, y: 50, width: 100, height: 200)
        ], in: CGSize(width: 200, height: 100))

        let left = try XCTUnwrap(frames[landscape])
        let right = try XCTUnwrap(frames[portrait])
        XCTAssertEqual(left, CGRect(x: 40, y: 60, width: 80, height: 40))
        XCTAssertEqual(right, CGRect(x: 120, y: 0, width: 40, height: 80))
    }

    private func option(
        displayID: CGDirectDisplayID, uuid: UUID = UUID(),
        frame: CGRect = CGRect(x: 0, y: 0, width: 120, height: 80)
    ) -> DisplayOption {
        DisplayOption(target: DisplayTarget(displayID: displayID, persistentID: uuid),
                      name: "显示器", frame: frame, isPrimary: false)
    }
}
