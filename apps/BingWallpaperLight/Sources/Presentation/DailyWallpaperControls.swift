import Observation
import SwiftUI

@MainActor
@Observable
final class DailyWallpaperModeController {
    private(set) var state = WallpaperAutomationState.initial
    private(set) var errorMessage: String?
    private(set) var isBusy = false
    private let store: WallpaperAutomationStore?
    private let registration: any WallpaperBackgroundRegistration
    private let now: () -> Date

    init(store: WallpaperAutomationStore?, registration: any WallpaperBackgroundRegistration, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.registration = registration
        self.now = now
    }

    var status: WallpaperBackgroundStatus {
        state.backgroundUpdateRequested == true ? .notRegistered : (state.backgroundStatus ?? .notRegistered)
    }

    func refresh() {
        if let stored = try? store?.read() {
            state = stored
        }
    }

    func refreshBackground() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        refresh()
        guard state.mode == .daily else { return }
        try? await registration.run()
        refresh()
    }

    func select(_ mode: WallpaperChangeMode, display: UUID?, explicitlySelected: Bool = false) async {
        guard !isBusy, let store else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        refresh()
        let directoryExists = FileManager.default.fileExists(atPath: store.directory.path)
        if mode == .daily {
            guard let display else {
                if state.mode != .daily || status != .requiresApproval {
                    errorMessage = "所选显示器已不可用，请重新选择。"
                }
                return
            }
            let pendingApproval = status == .requiresApproval || status == .notRegistered
            let retryingDefault = state.mode == .daily && pendingApproval && !explicitlySelected
            let target = retryingDefault ? state.displayUUID ?? display : display
            do {
                if !directoryExists {
                    try await registration.run()
                }
                state = try store.choose(.daily, display: target, updatingBackground: true)
                try await registration.run()
                refresh()
            } catch let error as WallpaperAutomationStoreError {
                errorMessage = error.localizedDescription
            } catch {
                errorMessage = "无法启动后台助手。请允许 App 和助手运行，再点击「每日自动」。"
            }
        } else {
            guard directoryExists else { return }
            var confirmed = false
            do {
                state = try store.choose(.manual, updatingBackground: true)
                confirmed = true
                try await registration.run()
                refresh()
                if state.backgroundUpdateRequested == true || status == .unavailable {
                    errorMessage = "已切回仅手动。macOS 未能移除后台项目。"
                }
            } catch {
                errorMessage = confirmed
                    ? "已切回仅手动。macOS 未能移除后台项目。"
                    : "无法确认自动换图已停止。请重试，或在系统设置中关闭后台运行。"
            }
        }
    }

    func openSettings() { registration.openSettings() }

    var message: String? {
        if let errorMessage { return errorMessage }
        guard state.mode == .daily else { return nil }
        switch status {
        case .requiresApproval: return "请在系统设置中允许 BingWallpaperLight 后台运行，再点击「每日自动」。"
        case .notRegistered: return "后台项目尚未启动，请再次点击「每日自动」。"
        case .unavailable: return "后台助手暂不可用。请将 App 放入「应用程序」并检查后台权限。"
        case .enabled:
            let today = WallpaperDate.inChina(containing: now()).isoDate
            if let date = state.lastAppliedDate, date >= today {
                if let appliedDisplay = state.lastAppliedDisplayUUID, appliedDisplay == state.displayUUID {
                    return "今日壁纸已自动更换。"
                }
                return "今日自动换图已完成，下个推荐日将按所选屏幕更新。"
            }
            switch state.feedback {
            case .displayUnavailable: return "等待所选显示器重新连接。"
            case .failed: return "暂时无法自动更换，将稍后重试。"
            case .uncertain: return "今日的操作结果待确认，下一推荐日将恢复检查。"
            case .applied, .waiting, nil: return "已启用，等待当天壁纸。"
            }
        }
    }
}

struct DailyWallpaperControls: View {
    @Environment(\.scenePhase) private var scenePhase
    let controller: DailyWallpaperModeController
    let target: () -> (id: UUID?, explicit: Bool)

    var body: some View {
        HStack(spacing: 12) {
            HStack {
                modeButton("每日自动", mode: .daily, identifier: "gallery.dailyWallpaper")
                modeButton("仅手动", mode: .manual, identifier: "gallery.manualWallpaper")
            }
            .fixedSize(horizontal: true, vertical: false)
            .disabled(controller.isBusy)
            .accessibilityIdentifier("gallery.wallpaperMode")

            if let message = controller.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if controller.status == .requiresApproval || controller.status == .unavailable {
                Button("打开系统设置") { controller.openSettings() }
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .task {
            await controller.refreshBackground()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
                if controller.state.mode == .daily && !controller.isBusy { controller.refresh() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await controller.refreshBackground() } }
        }
    }

    private func modeButton(_ title: String, mode: WallpaperChangeMode, identifier: String) -> some View {
        let selected = controller.state.mode == mode
        return Button(title) {
            let selection = mode == .daily ? target() : (id: nil, explicit: false)
            Task { await controller.select(mode, display: selection.id, explicitlySelected: selection.explicit) }
        }
        .buttonStyle(.bordered)
        .tint(selected ? .accentColor : .secondary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
