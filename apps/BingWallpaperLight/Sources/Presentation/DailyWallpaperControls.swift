import Observation
import SwiftUI

@MainActor
@Observable
final class DailyWallpaperModeController {
    private(set) var state = WallpaperAutomationState.initial
    private(set) var errorMessage: String?
    private(set) var isBusy = false
    private let access: any WallpaperAutomationAccess
    private let registration: any WallpaperBackgroundRegistration

    init(access: any WallpaperAutomationAccess, registration: any WallpaperBackgroundRegistration) {
        self.access = access
        self.registration = registration
    }

    var status: WallpaperBackgroundStatus {
        state.backgroundUpdateRequested == true ? .notRegistered : (state.backgroundStatus ?? .notRegistered)
    }

    func refresh() async {
        if let stored = try? await access.withStore(allowChoosing: false, { try $0.read() }) {
            state = stored
        }
    }

    func refreshBackground() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await refresh()
        guard state.mode == .daily else { return }
        try? await registration.run()
        await refresh()
    }

    func select(_ mode: WallpaperChangeMode, display: UUID?) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        if mode == .daily {
            guard let display else {
                errorMessage = "无法识别窗口所在屏幕，请重试。"
                return
            }
            do {
                do {
                    state = try await access.withStore(allowChoosing: false) {
                        try $0.choose(.daily, display: display, updatingBackground: true)
                    }
                } catch ArchiveFolderError.folderUnavailable {
                    try await registration.run()
                    state = try await access.withStore(allowChoosing: true) {
                        try $0.choose(.daily, display: display, updatingBackground: true)
                    }
                }
                try await registration.run()
                await refresh()
            } catch is CancellationError {
                errorMessage = Self.directoryAuthorization
            } catch ArchiveFolderError.folderUnavailable {
                errorMessage = Self.directoryAuthorization
            } catch ArchiveFolderError.authorizationFailed {
                errorMessage = Self.directoryAuthorization
            } catch WallpaperAutomationStoreError.unavailable {
                errorMessage = Self.directoryAuthorization
            } catch {
                errorMessage = "无法启动后台助手。请允许 App 和助手运行，再点击「每日自动」。"
            }
        } else {
            var confirmed = false
            do {
                state = try await access.withStore(allowChoosing: true) {
                    try $0.choose(.manual, updatingBackground: true)
                }
                confirmed = true
                try await registration.run()
                await refresh()
                if state.backgroundUpdateRequested == true || status == .unavailable {
                    errorMessage = "已切回仅手动。macOS 未能移除后台项目。"
                }
            } catch {
                errorMessage = confirmed
                    ? "已切回仅手动。macOS 未能移除后台项目。"
                    : "无法确认自动换图已停止。请重新授权目录，或在系统设置中关闭后台运行。"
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
            switch state.feedback {
            case .applied: return "今日壁纸已自动更换。"
            case .displayUnavailable: return "等待所选显示器重新连接。"
            case .failed: return "暂时无法自动更换，将稍后重试。"
            case .uncertain: return "今日的操作结果待确认，下一推荐日将恢复检查。"
            case .waiting, nil: return "已启用，等待当天壁纸。"
            }
        }
    }

    private static let directoryAuthorization = "每日自动需要访问专用设置目录。请再次点击「每日自动」授权。"
}

struct DailyWallpaperControls: View {
    @Environment(\.scenePhase) private var scenePhase
    let controller: DailyWallpaperModeController
    let target: () -> DisplayTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                modeButton("每日自动", mode: .daily, identifier: "gallery.dailyWallpaper")
                modeButton("仅手动", mode: .manual, identifier: "gallery.manualWallpaper")
            }
            .disabled(controller.isBusy)
            .accessibilityIdentifier("gallery.wallpaperMode")

            if let message = controller.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            if controller.status == .requiresApproval || controller.status == .unavailable {
                Button("打开系统设置") { controller.openSettings() }
            }
        }
        .task {
            await controller.refreshBackground()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
                if controller.state.mode == .daily && !controller.isBusy { await controller.refresh() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await controller.refreshBackground() } }
        }
    }

    private func modeButton(_ title: String, mode: WallpaperChangeMode, identifier: String) -> some View {
        let selected = controller.state.mode == mode
        return Button(title) {
            let display = mode == .daily ? target()?.persistentID : nil
            Task { await controller.select(mode, display: display) }
        }
        .buttonStyle(.bordered)
        .tint(selected ? .accentColor : .secondary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
