import AppKit
import CoreGraphics

struct DisplayTarget: Equatable, Sendable {
    let displayID: CGDirectDisplayID

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }

    @MainActor
    init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        self.init(displayID: number.uint32Value)
    }

    @MainActor
    func resolve() -> NSScreen? {
        NSScreen.screens.first { DisplayTarget(screen: $0) == self }
    }

    var persistentID: UUID? {
        guard let reference = CGDisplayCreateUUIDFromDisplayID(displayID) else { return nil }
        let bytes = CFUUIDGetUUIDBytes(reference.takeRetainedValue())
        return UUID(uuid: (
            bytes.byte0, bytes.byte1, bytes.byte2, bytes.byte3, bytes.byte4, bytes.byte5, bytes.byte6, bytes.byte7,
            bytes.byte8, bytes.byte9, bytes.byte10, bytes.byte11, bytes.byte12, bytes.byte13, bytes.byte14, bytes.byte15
        ))
    }

    @MainActor
    static func resolve(persistentID: UUID) -> DisplayTarget? {
        NSScreen.screens.compactMap(DisplayTarget.init(screen:)).first { $0.persistentID == persistentID }
    }
}
