import Foundation
import Observation
import ServiceManagement
import SwiftUI

enum WallpaperBackgroundStatus: Equatable {
    case enabled, requiresApproval, notRegistered, unavailable
}

@MainActor
protocol WallpaperBackgroundRegistration {
    var status: WallpaperBackgroundStatus { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

@MainActor
struct SystemWallpaperBackgroundRegistration: WallpaperBackgroundRegistration {
    private let agent = SMAppService.agent(plistName: "com.bingwallpaperlight.mac.daily.plist")

    var status: WallpaperBackgroundStatus {
        switch agent.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .notRegistered
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    func register() throws { try agent.register() }
    func unregister() throws { try agent.unregister() }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

@MainActor
@Observable
final class DailyWallpaperModeController {
    private(set) var state = WallpaperAutomationState.initial
    private(set) var status: WallpaperBackgroundStatus = .notRegistered
    private(set) var errorMessage: String?
    private let store: WallpaperAutomationStore?
    private let registration: any WallpaperBackgroundRegistration

    init(store: WallpaperAutomationStore?, registration: any WallpaperBackgroundRegistration) {
        self.store = store
        self.registration = registration
        refresh()
    }

    func refresh() {
        status = registration.status
        guard let store else { return }
        do {
            state = try store.read()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(_ mode: WallpaperChangeMode, display: UUID?) {
        errorMessage = nil
        guard let store else {
            if mode == .daily { errorMessage = sharedStoreUnavailableMessage }
            return
        }

        if mode == .daily {
            guard status != .unavailable else {
                errorMessage = "这个构建中的后台项目暂不可用。"
                return
            }
            guard let display else {
                errorMessage = "无法识别窗口所在屏幕，请重试。"
                return
            }
            do {
                state = try store.choose(.daily, display: display)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            do {
                if registration.status == .notRegistered { try registration.register() }
            } catch {
                if registration.status != .requiresApproval {
                    errorMessage = "无法启用后台运行，请在系统设置中检查后台许可。"
                }
            }
        } else {
            do {
                state = try store.choose(.manual)
                if registration.status == .enabled || registration.status == .requiresApproval {
                    try registration.unregister()
                }
            } catch {
                if state.mode == .manual {
                    errorMessage = "已停止自动换图。后台项目可在系统设置中移除。"
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
        status = registration.status
    }

    func openSettings() { registration.openSettings() }

    var message: String? {
        if let errorMessage { return errorMessage }
        guard store != nil else { return sharedStoreUnavailableMessage }
        guard state.mode == .daily else { return nil }
        switch status {
        case .requiresApproval: return "等待 macOS 允许后台运行。"
        case .notRegistered: return "后台项目尚未注册，请重新启用每日自动。"
        case .unavailable: return "后台项目暂不可用。"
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

    private var sharedStoreUnavailableMessage: String {
        "当前安装包支持手动换图。每日自动需要具有应用组授权的签名版本。"
    }
}

struct DailyWallpaperControls: View {
    let controller: DailyWallpaperModeController
    let target: () -> DisplayTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("壁纸更换模式", selection: Binding(
                get: { controller.state.mode },
                set: { controller.select($0, display: $0 == .daily ? target()?.persistentID : nil) }
            )) {
                Text("每日自动").tag(WallpaperChangeMode.daily)
                Text("仅手动").tag(WallpaperChangeMode.manual)
            }
            .pickerStyle(.segmented)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("gallery.wallpaperMode")

            if let message = controller.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            if controller.state.mode == .daily {
                switch controller.status {
                case .requiresApproval:
                    Button("打开系统设置") { controller.openSettings() }
                case .notRegistered:
                    Button("重试启用") { controller.select(.daily, display: controller.state.displayUUID) }
                case .enabled, .unavailable:
                    EmptyView()
                }
            }
        }
        .task {
            controller.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
                if controller.state.mode == .daily { controller.refresh() }
            }
        }
    }
}
