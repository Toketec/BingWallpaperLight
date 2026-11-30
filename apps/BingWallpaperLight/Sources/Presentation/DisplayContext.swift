import AppKit
import Observation
import SwiftUI

struct DisplayOption: Identifiable, Equatable {
    let target: DisplayTarget
    var name: String
    let frame: CGRect
    let isPrimary: Bool

    var id: UUID { target.persistentID }
}

@MainActor
@Observable
final class DisplayContext {
    @ObservationIgnored weak var window: NSWindow?
    private(set) var options: [DisplayOption] = []
    private var windowDisplayID: UUID?
    private var explicitDisplayID: UUID?

    var selection: DisplayOption? {
        options.first { $0.id == (explicitDisplayID ?? windowDisplayID) }
    }

    var hasExplicitSelection: Bool { explicitDisplayID != nil }
    var selectedDisplayIsUnavailable: Bool { hasExplicitSelection && selection == nil }

    func refresh() {
        let primary = DisplayTopology.representativeID(for: CGMainDisplayID())
        let connected = DisplayTopology.connectedScreens().map { target, screen in
            DisplayOption(target: target, name: screen.localizedName, frame: screen.frame,
                          isPrimary: target.displayID == primary)
        }
        let windowDisplay = window?.screen.flatMap(DisplayTarget.init(screen:))?.persistentID
        update(options: connected, windowDisplayID: windowDisplay)
    }

    func update(options: [DisplayOption], windowDisplayID: UUID?) {
        let nameCounts = Dictionary(grouping: options, by: \.name).mapValues(\.count)
        var nameNumbers: [String: Int] = [:]
        let ordered = options.sorted { left, right in
            if left.frame.maxY != right.frame.maxY { return left.frame.maxY > right.frame.maxY }
            if left.frame.minX != right.frame.minX { return left.frame.minX < right.frame.minX }
            return left.id.uuidString < right.id.uuidString
        }
        self.options = ordered.map { option in
            guard (nameCounts[option.name] ?? 0) > 1 else { return option }
            var labeled = option
            let number = nameNumbers[option.name, default: 0] + 1
            nameNumbers[option.name] = number
            labeled.name = "\(option.name) \(number)"
            return labeled
        }
        self.windowDisplayID = windowDisplayID
    }

    @discardableResult
    func select(_ id: UUID) -> Bool {
        guard options.contains(where: { $0.id == id }) else { return false }
        explicitDisplayID = id
        return true
    }

    func capture() -> DisplayOption? {
        refresh()
        return selection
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
        private weak var observedWindow: NSWindow?

        init(displayContext: DisplayContext) {
            self.displayContext = displayContext
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                displayContext?.window = window
                center.addObserver(self, selector: #selector(refreshDisplayContext),
                                   name: NSWindow.didChangeScreenNotification, object: window)
                center.addObserver(self, selector: #selector(refreshDisplayContext),
                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
            } else if displayContext?.window === observedWindow {
                displayContext?.window = nil
            }
            observedWindow = window
            Task { @MainActor [weak self] in self?.refreshDisplayContext() }
        }

        @objc private func refreshDisplayContext() { displayContext?.refresh() }
    }
}
