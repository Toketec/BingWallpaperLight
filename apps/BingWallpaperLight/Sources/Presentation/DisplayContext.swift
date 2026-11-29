import AppKit
import SwiftUI

struct DisplayTarget: Equatable, Sendable {
    let displayID: CGDirectDisplayID

    @MainActor
    func resolve() -> NSScreen? {
        NSScreen.screens.first { DisplayContext.identifier(for: $0) == displayID }
    }
}

@MainActor
final class DisplayContext {
    weak var window: NSWindow?

    func capture() -> DisplayTarget? {
        guard let screen = window?.screen, let displayID = Self.identifier(for: screen) else { return nil }
        return DisplayTarget(displayID: displayID)
    }

    fileprivate static func identifier(for screen: NSScreen) -> CGDirectDisplayID? {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number?.uint32Value
    }
}

struct GalleryWindowObserver: NSViewRepresentable {
    let context: DisplayContext

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(displayContext: self.context)
    }

    func updateNSView(_ view: ObserverView, context: Context) {}

    @MainActor
    final class ObserverView: NSView {
        private weak var displayContext: DisplayContext?

        init(displayContext: DisplayContext) {
            self.displayContext = displayContext
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            displayContext?.window = window
        }
    }
}
