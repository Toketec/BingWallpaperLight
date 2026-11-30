import AppKit
import SwiftUI

enum FullscreenPreviewError: LocalizedError {
    case displayUnavailable

    var errorDescription: String? { "所选显示器已不可用，请重新选择。" }
}

@MainActor
final class FullscreenPreviewController: NSObject {
    private var preview: PreviewWindow?
    private var activeTarget: DisplayTarget?
    private weak var owner: NSWindow?
    private weak var previousResponder: NSResponder?
    private var onDismiss: (() -> Void)?
    private var onDisplayUnavailable: (() -> Void)?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenConfigurationChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    var isPresenting: Bool { preview != nil }

    func present(
        _ image: CGImage,
        on target: DisplayTarget,
        returningTo owner: NSWindow,
        onDisplayUnavailable: @escaping () -> Void = {},
        onDismiss: @escaping () -> Void
    ) throws {
        guard !isPresenting else { return }
        guard let screen = target.resolve() else { throw FullscreenPreviewError.displayUnavailable }

        self.owner = owner
        previousResponder = owner.firstResponder
        self.onDismiss = onDismiss
        self.onDisplayUnavailable = onDisplayUnavailable
        activeTarget = target

        let window = PreviewWindow(
            contentRect: screen.frame, styleMask: .borderless,
            backing: .buffered, defer: false
        )
        window.identifier = NSUserInterfaceItemIdentifier("BingWallpaperLight.fullscreenPreview")
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.isOpaque = true
        window.level = .popUpMenu
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.hidesOnDeactivate = true
        window.animationBehavior = .none
        window.onEscape = { [weak self] in self?.dismiss() }
        window.contentView = NSHostingView(rootView: PreviewContent(image: image) { [weak self] in
            self?.dismiss()
        })
        window.setFrame(screen.frame, display: true)
        preview = window
        window.makeKeyAndOrderFront(nil)
    }

    func dismiss(restoreFocus: Bool = true) {
        guard let window = preview else { return }
        let previousWindow = owner
        let previousResponder = previousResponder
        let completion = onDismiss
        preview = nil
        activeTarget = nil
        owner = nil
        self.previousResponder = nil
        onDismiss = nil
        onDisplayUnavailable = nil
        window.close()

        if restoreFocus, let previousWindow, previousWindow.isVisible {
            previousWindow.makeKeyAndOrderFront(nil)
            if let previousResponder {
                previousWindow.makeFirstResponder(previousResponder)
            }
            completion?()
        }
    }

    @objc private func screenConfigurationChanged() {
        guard let preview, let activeTarget else { return }
        guard let screen = activeTarget.resolve() else {
            let report = onDisplayUnavailable
            dismiss()
            report?()
            return
        }
        preview.setFrame(screen.frame, display: true)
    }
}

private final class PreviewWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1b}" {
            onEscape?()
        } else {
            super.sendEvent(event)
        }
    }
}

private struct PreviewContent: View {
    let image: CGImage
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geometry in
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .background(.black)
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Label("退出试用", systemImage: "xmark")
                    .padding(10)
                    .background(.black.opacity(0.72), in: .rect(cornerRadius: 8))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .focusable()
            .keyboardShortcut(.cancelAction)
            .help("按 Esc 退出试用")
            .padding(20)
        }
        .ignoresSafeArea()
    }
}
