import AppKit
import CoreGraphics

struct DisplayTarget: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let persistentID: UUID

    @MainActor
    init?(screen: NSScreen) {
        guard let rawID = DisplayTopology.displayID(for: screen) else { return nil }
        let displayID = DisplayTopology.representativeID(for: rawID)
        guard let persistentID = Self.uuid(for: displayID) else { return nil }
        self.init(displayID: displayID, persistentID: persistentID)
    }

    init(displayID: CGDirectDisplayID, persistentID: UUID) {
        self.displayID = displayID
        self.persistentID = persistentID
    }

    @MainActor
    func resolve() -> NSScreen? {
        DisplayTopology.connectedScreens().first { $0.target.persistentID == persistentID }?.screen
    }

    private static func uuid(for displayID: CGDirectDisplayID) -> UUID? {
        guard let reference = CGDisplayCreateUUIDFromDisplayID(displayID) else { return nil }
        let bytes = CFUUIDGetUUIDBytes(reference.takeRetainedValue())
        return UUID(uuid: (
            bytes.byte0, bytes.byte1, bytes.byte2, bytes.byte3, bytes.byte4, bytes.byte5, bytes.byte6, bytes.byte7,
            bytes.byte8, bytes.byte9, bytes.byte10, bytes.byte11, bytes.byte12, bytes.byte13, bytes.byte14, bytes.byte15
        ))
    }

    @MainActor
    static func resolve(persistentID: UUID) -> DisplayTarget? {
        DisplayTopology.connectedScreens().first { $0.target.persistentID == persistentID }?.target
    }
}

enum DisplayTopology {
    @MainActor
    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number?.uint32Value
    }

    static func representativeID(
        for displayID: CGDirectDisplayID,
        mirrors: (CGDirectDisplayID) -> CGDirectDisplayID = CGDisplayMirrorsDisplay,
        hardwarePrimary: (CGDirectDisplayID) -> CGDirectDisplayID = CGDisplayPrimaryDisplay
    ) -> CGDirectDisplayID {
        let source = mirrors(displayID)
        return hardwarePrimary(source == kCGNullDirectDisplay ? displayID : source)
    }

    @MainActor
    static func connectedScreens() -> [(target: DisplayTarget, screen: NSScreen)] {
        var byDisplay: [CGDirectDisplayID: (target: DisplayTarget, screen: NSScreen)] = [:]
        for screen in NSScreen.screens {
            guard let target = DisplayTarget(screen: screen) else { continue }
            if byDisplay[target.displayID] == nil || displayID(for: screen) == target.displayID {
                byDisplay[target.displayID] = (target, screen)
            }
        }
        let byUUID = Dictionary(grouping: byDisplay.values, by: { $0.target.persistentID })
        // Ambiguous UUIDs cannot route a captured request to a specific screen.
        return byUUID.values.compactMap { $0.count == 1 ? $0.first : nil }
    }
}
