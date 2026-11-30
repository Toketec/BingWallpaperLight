import AppKit
import SwiftUI

struct DisplayPickerView: View {
    let display: DisplayContext
    @State private var isPresented = false
    @FocusState private var targetFocused: Bool

    var body: some View {
        Button {
            display.refresh()
            isPresented = true
        } label: {
            Label(display.selection?.name ?? "选择显示器", systemImage: "display")
                .lineLimit(1)
                .frame(maxWidth: 170)
        }
        .focusable()
        .focused($targetFocused)
        .help("选择目标显示器")
        .accessibilityLabel("选择目标显示器")
        .accessibilityValue(display.selection?.name ?? "未选择")
        .accessibilityIdentifier("gallery.displays")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("选择显示器").font(.headline)
                if display.options.isEmpty {
                    Text("当前没有可用的显示器。")
                        .foregroundStyle(.secondary)
                } else {
                    arrangement
                        .frame(width: 350, height: 184)
                }
            }
            .padding(16)
        }
        .onChange(of: isPresented) { _, presented in
            if !presented { targetFocused = true }
        }
    }

    private var arrangement: some View {
        GeometryReader { geometry in
            let screenFrames = Dictionary(uniqueKeysWithValues: display.options.map { ($0.id, $0.frame) })
            let tiles = DisplayMapLayout.frames(for: screenFrames, in: geometry.size)
            ZStack(alignment: .topLeading) {
                ForEach(display.options) { option in
                    if let frame = tiles[option.id] {
                        displayButton(option)
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
        }
    }

    private func displayButton(_ option: DisplayOption) -> some View {
        let selected = display.selection?.id == option.id
        let caption = option.isPrimary ? "\(option.name)，主显示器" : option.name
        return Button {
            display.refresh()
            if display.select(option.id) { isPresented = false }
        } label: {
            Text(option.name)
                .font(.caption.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(selected ? Color.accentColor.opacity(0.17) : Color(nsColor: .controlBackgroundColor),
                            in: .rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.45),
                                      lineWidth: selected ? 2 : 1)
                }
                .contentShape(.rect)
                .padding(2)
        }
        .buttonStyle(.plain)
        .focusable()
        .help(caption)
        .accessibilityLabel(caption)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum DisplayMapLayout {
    static func frames(for screens: [UUID: CGRect], in size: CGSize) -> [UUID: CGRect] {
        let drawable = screens.filter { $0.value.width > 0 && $0.value.height > 0 }
        let union = drawable.values.reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull, !union.isEmpty, size.width > 0, size.height > 0 else { return [:] }
        let scale = min(size.width / union.width, size.height / union.height)
        let originX = (size.width - union.width * scale) / 2
        let originY = (size.height - union.height * scale) / 2
        return drawable.mapValues { frame in
            CGRect(x: originX + (frame.minX - union.minX) * scale,
                   y: originY + (union.maxY - frame.maxY) * scale,
                   width: frame.width * scale, height: frame.height * scale)
        }
    }
}
