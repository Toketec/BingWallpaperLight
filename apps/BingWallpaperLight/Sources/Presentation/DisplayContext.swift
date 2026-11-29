import AppKit
import SwiftUI

@MainActor
final class DisplayContext {
    weak var window: NSWindow?

    func capture() -> DisplayTarget? {
        window?.screen.flatMap(DisplayTarget.init(screen:))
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
