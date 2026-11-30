import SwiftUI

struct GalleryView: View {
    @State private var display = DisplayContext()
    @State private var preview = FullscreenPreviewController()
    @State private var previewError: String?
    @State private var showsApplyFeedback = false
    @FocusState private var trialFocused: Bool
    let model: GalleryModel
    let dailyWallpaper: DailyWallpaperModeController

    private enum SidebarItem: Hashable {
        case latest
        case history
        case wallpaper(WallpaperID)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 206, ideal: 238, max: 300)
        } detail: {
            detail
                .background {
                    GalleryWindowObserver(context: display)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 690, minHeight: 500)
        .onChange(of: model.selectedWallpaper) { _, _ in
            previewError = nil
            showsApplyFeedback = false
        }
        .onChange(of: display.selection?.id) { _, id in
            if id != nil && display.hasExplicitSelection { previewError = nil }
        }
        .onDisappear {
            preview.dismiss(restoreFocus: false)
            model.stopBrowsing()
        }
        .task(id: displayedApplyState) {
            guard case .applied = displayedApplyState else { return }
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            if !Task.isCancelled { showsApplyFeedback = false }
        }
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            Section {
                Label("最新推荐", systemImage: "sparkles")
                    .tag(SidebarItem.latest)
                    .accessibilityIdentifier("gallery.latest")
                Label("历史推荐", systemImage: "calendar")
                    .tag(SidebarItem.history)
                    .accessibilityIdentifier("gallery.history")
            }

            if case .history = model.scope {
                Section("推荐日期") {
                    monthControls
                    ForEach(model.page?.wallpapers ?? []) { wallpaper in
                        HistoryRow(wallpaper: wallpaper, model: model)
                            .tag(SidebarItem.wallpaper(wallpaper.id))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("BingWallpaperLight")
    }

    private var sidebarSelection: Binding<SidebarItem?> {
        Binding {
            switch model.scope {
            case .latest: return .latest
            case .history:
                return model.selectedWallpaper.map { .wallpaper($0.id) } ?? .history
            }
        } set: { item in
            switch item {
            case .latest: model.showLatest()
            case .history: model.showHistory()
            case .wallpaper(let id): model.select(id)
            case nil: break
            }
        }
    }

    private var monthControls: some View {
        HStack(spacing: 8) {
            Picker("年份", selection: Binding(
                get: { model.historyMonth.year },
                set: { model.changeHistoryYear($0) }
            )) {
                ForEach((GalleryMonth.archiveStart.year...model.currentMonth.year).reversed(), id: \.self) { year in
                    Text("\(String(year)) 年").tag(year)
                }
            }
            .accessibilityIdentifier("gallery.year")

            Picker("月份", selection: Binding(
                get: { model.historyMonth.month },
                set: { model.changeHistoryMonth(to: GalleryMonth(year: model.historyMonth.year, month: $0)) }
            )) {
                if let months = model.historyMonths(in: model.historyMonth.year) {
                    ForEach(months, id: \.self) { month in
                        Text("\(month) 月").tag(month)
                    }
                }
            }
            .accessibilityIdentifier("gallery.month")
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }

    private var detail: some View {
        GeometryReader { viewport in
            let padding: CGFloat = 16
            VStack(alignment: .leading, spacing: 12) {
                heading
                DailyWallpaperControls(controller: dailyWallpaper) {
                    let target = display.capture()
                    return (target?.id, display.hasExplicitSelection)
                }
                catalogNotice
                if let wallpaper = model.selectedWallpaper {
                    picture
                        .layoutPriority(-1)
                    wallpaperFooter(for: wallpaper)
                } else {
                    emptyGallery
                }
            }
            .frame(width: max(0, min(1000, viewport.size.width - 2 * padding)),
                   height: max(0, viewport.size.height - 2 * padding), alignment: .topLeading)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func wallpaperFooter(for wallpaper: Wallpaper) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    information(for: wallpaper)
                    Spacer(minLength: 8)
                    actions.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    information(for: wallpaper)
                    actions
                }
            }
            feedback
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(headingTitle)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Bing 中国区每日壁纸")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
            if model.catalogLoad == .loading, model.page != nil {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("正在刷新推荐")
            }
            Button {
                model.reloadCatalog()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(model.catalogLoad == .loading)
            .keyboardShortcut("r")
        }
    }

    private var headingTitle: String {
        switch model.scope {
        case .latest: return "最新推荐"
        case .history(let month): return "\(month.year) 年 \(month.month) 月"
        }
    }

    @ViewBuilder
    private var catalogNotice: some View {
        if let page = model.page {
            if case .failed(let message) = model.catalogLoad {
                notice(message, symbol: "exclamationmark.triangle", canRetry: true)
            } else if page.status == .stale {
                notice("暂时无法刷新，正在查看上次缓存的推荐。", symbol: "clock.arrow.circlepath", canRetry: true)
            } else if page.status == .partial {
                let text = page.missingDates.isEmpty
                    ? "部分推荐暂不可用。"
                    : "有 \(page.missingDates.count) 天暂未找到推荐记录。"
                notice(text, symbol: "exclamationmark.triangle", canRetry: true)
            } else if model.scope == .latest, let newest = page.wallpapers.first, newest.id.date < model.today {
                notice("今日推荐尚未发布，正在显示最近一张。", symbol: "clock", canRetry: false)
            }
        }
    }

    private func notice(_ message: String, symbol: String, canRetry: Bool) -> some View {
        HStack(spacing: 12) {
            Label(message, systemImage: symbol)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("gallery.catalogStatus")
            Spacer(minLength: 0)
            if canRetry {
                Button("重试") { model.reloadCatalog() }
                    .disabled(model.catalogLoad == .loading)
                    .controlSize(.small)
            }
        }
        .font(.callout)
        .padding(10)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
    }

    @ViewBuilder
    private var emptyGallery: some View {
        Group {
            switch model.catalogLoad {
            case .idle, .loading:
                ProgressView("正在加载壁纸推荐…")
            case .failed(let message):
                VStack(spacing: 12) {
                    Label("无法加载推荐", systemImage: "wifi.exclamationmark")
                        .font(.headline)
                    Text(message)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("重试") { model.reloadCatalog() }
                }
            case .ready:
                ContentUnavailableView(
                    "暂无可浏览的推荐", systemImage: "photo.on.rectangle",
                    description: Text("可以刷新推荐，或选择其他月份。")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var picture: some View {
        GeometryReader { geometry in
            let aspectRatio = 16.0 / 9.0
            let width = max(0, min(geometry.size.width, geometry.size.height * aspectRatio))
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if let picture = model.picture {
                    Image(decorative: picture.pixels, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(model.selectedWallpaper?.title ?? "所选壁纸")
                        .accessibilityIdentifier("gallery.picture")
                } else if case .failed(let message) = model.pictureLoad {
                    VStack(spacing: 8) {
                        Label("无法加载图片", systemImage: "photo")
                            .font(.headline)
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重试图片") { model.retryPicture() }
                    }
                    .padding(12)
                } else {
                    ProgressView("正在加载图片…")
                }
            }
            .frame(width: width, height: width / aspectRatio)
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                if displayedApplyState != .idle {
                    operationFeedback(displayedApplyState, name: "应用")
                        .font(.callout)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: .rect(cornerRadius: 8))
                        .accessibilityIdentifier("gallery.applyFeedback")
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var displayedApplyState: GalleryOperationState {
        showsApplyFeedback ? model.operationState(.apply) : .idle
    }

    private func information(for wallpaper: Wallpaper) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let date = wallpaper.id.date
            Text("\(String(date.year)) 年 \(date.month) 月 \(date.day) 日")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("gallery.selectedDate")
            if let title = wallpaper.title, !title.isEmpty {
                Text(title).font(.title3.weight(.semibold))
            }
            if let attribution = wallpaper.copyright, !attribution.isEmpty {
                Text(attribution)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                openTrial()
            } label: {
                Label("试用", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .disabled(model.picture == nil || display.selection == nil)
            .focusable()
            .focused($trialFocused)
            .help("全屏试用（⌘P）")
            .keyboardShortcut("p")
            .accessibilityIdentifier("gallery.trial")

            DisplayPickerView(display: display)

            Button {
                let target = display.capture()
                model.apply(to: target?.target, displayName: target?.name)
                showsApplyFeedback = true
            } label: {
                Label("应用", systemImage: "desktopcomputer")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canApply || display.selection == nil)
            .accessibilityIdentifier("gallery.apply")

            Button {
                model.download()
            } label: {
                Label("下载", systemImage: "arrow.down.to.line")
            }
            .disabled(!model.canDownload)
            .accessibilityIdentifier("gallery.download")
        }
    }

    @ViewBuilder
    private var feedback: some View {
        if let previewError {
            Label(previewError, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        } else if display.selectedDisplayIsUnavailable {
            Label("所选显示器已不可用，请重新选择。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
        operationFeedback(model.operationState(.download), name: "下载")
        operationFeedback(model.operationState(.reveal), name: "在访达显示")
        if model.selectedReceipt != nil {
            Button("在访达显示", systemImage: "folder") { model.reveal() }
                .disabled(!model.canReveal)
        }
    }

    @ViewBuilder
    private func operationFeedback(_ state: GalleryOperationState, name: String) -> some View {
        switch state {
        case .idle, .revealed:
            EmptyView()
        case .inProgress:
            ProgressView("\(name)中…").controlSize(.small)
        case .applied(let displayName):
            Label("已应用到\(displayName)", systemImage: "checkmark.circle")
        case .downloaded(let receipt):
            let filename = receipt.fileURL.lastPathComponent
            let message = receipt.disposition == .reused ? "已复用原图 \(filename)" : "已保存原图 \(filename)"
            VStack(alignment: .leading, spacing: 4) {
                Label(message, systemImage: "checkmark.circle")
                Text(receipt.fileURL.deletingLastPathComponent().path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        case .cancelled:
            Text("已取消\(name)").foregroundStyle(.secondary)
        case .failed(let message):
            Label("\(name)失败。\(message)", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
    }

    private func openTrial() {
        guard let picture = model.picture, !preview.isPresenting else { return }
        guard let window = display.window, let target = display.capture() else {
            previewError = FullscreenPreviewError.displayUnavailable.localizedDescription
            return
        }

        previewError = nil
        do {
            try preview.present(picture.pixels, on: target.target, returningTo: window, onDisplayUnavailable: {
                previewError = FullscreenPreviewError.displayUnavailable.localizedDescription
            }) {
                Task { @MainActor in
                    await Task.yield()
                    trialFocused = true
                }
            }
        } catch {
            previewError = error.localizedDescription
        }
    }
}

private struct HistoryRow: View {
    @State private var thumbnail: CGImage?
    let wallpaper: Wallpaper
    let model: GalleryModel

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 52, height: 32)
            .clipShape(.rect(cornerRadius: 5))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(wallpaper.id.date.month) 月 \(wallpaper.id.date.day) 日")
                    .font(.callout.monospacedDigit())
                if let title = wallpaper.title, !title.isEmpty {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("gallery.day.\(wallpaper.id.date.isoDate)")
        .task(id: wallpaper.imageID) {
            thumbnail = nil
            let result = await model.thumbnail(for: wallpaper)
            if !Task.isCancelled { thumbnail = result }
        }
    }
}
