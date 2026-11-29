# spec-004 每日自动换壁纸

实现 Sprint 001 的「每日自动」与「仅手动」。以[冲刺功能](../../docs/SPRINT-features.md)和[当前架构](../../../../architecture/architecture.md)为基线。主 App 完全退出后，自动功能在登录的 macOS 用户会话中继续。

## 架构落地边界

### 进入状态

v0.1.0 已交付原生窗口、Bing 中国区目录、试用、手动应用、4K 归档及访达定位。应用使用单用户 macOS App Sandbox，已应用图片保存在应用支持目录。

### 本规格实现程度

- 主窗口提供互斥的「每日自动」「仅手动」模式选择。默认手动，无历史设置时升级也采用手动。手动「应用」在两种模式下都可用。
- 启用自动时捕获当前窗口所在显示器的持久 UUID。批准后由内嵌的用户级 Launch Agent 独立运行，涵盖完全退出主 App、重新登录与唤醒。目标屏幕离线时等待该屏幕恢复。
- 代理按北京时间使用 Bing 中国区当天已发布的推荐。启用、登录、唤醒或屏幕变更时检查；数据暂缺或操作暂失败时以受控间隔重查。每天确认成功至多一次。仅准备真正用于应用的 UHD，不写用户永久收藏。
- 主 App 显示选中模式和授权或运行状态。切回手动先提交共享模式，再注销后台项。界面显示手动成功后，之前发起的后台任务不能再写系统墙纸。
- UI 和代理通过同一个安全应用组共享状态。外部系统仅使用 Apple 的 ServiceManagement 与系统墙纸接口。[跨进程状态契约](../../../../assets/interfaces/wallpaper-automation-state.md)定义字段、负责人、兼容性和锁语义。

### 退出状态

可用构建在获得后台许可后，退出主 App 仍能对原目标屏幕每日换图。重新登录恢复已选模式，手动模式停止自动变更。后台权限、目标屏幕缺失、网络及结果异常均可辨识。

### 临时实现与收口责任

XCTest 使用时钟、后台注册、Bing 响应和墙纸调用替身，均使用正式契约。本规格负责签名后的代理嵌入、两进程联调及真实用户会话验收。

## 架构方案

使用 SMAppService.agent 注册内嵌的用户级 Launch Agent。代理独立于 SwiftUI 窗口及主进程生命周期，并通过系统登录项管理权限。主 App 与代理使用经过验证的同一签名身份和 App Group。应用组不可用时，保持手动功能并提示自动模式暂不可用。首个签名构建必须核实当前可用的签名配置能支持两进程共享和后台注册。

后台仅调用现有近期目录和桌面应用能力。用稳定显示器 UUID 查得当前屏幕标识后传给现有桌面调度。沿用应用支持目录中的原图持久化和当前屏幕裁切方式。系统唤醒或重启后只检查当天。

主 App 和代理通过共享锁串行调用系统墙纸接口。代理在调用前持锁写入 applying 记录。明确失败可重试。进程异常退出时，如能确认系统正使用预期文件，则补记成功；无法确定时把该日标为结果待确认，等次日再自动应用。成功日期、模式和目标均由用户级共享状态持久化。

## Context from Dependencies

- 001 · WallpaperCatalog.latest() 读取 Bing 中国区近期列表。推荐日为北京时间公历日期。
- 001 · WallpaperImageProvider 可按图片获取已验证 UHD。
- 002 · 当前窗口提供 DisplayTarget；手动快捷入口继续按原有选择走。
- 003 · DesktopWallpaperApplier 持久化 UHD，按当前显示器标识在主线程设置桌面，并对同一屏幕串行化。
- 004 · 主 App 与代理以 wallpaper-automation-v1.json 及约定的排他锁为唯一跨进程状态边界。

## 验收条件

- 首次安装和 v0.1.0 升级默认手动，启动、唤醒、浏览、试用均不会触发自动应用。
- 启用自动并授权后，主进程完全退出，代理仍能对指定屏幕换图；再次登录仍按已选模式运行。
- 同一推荐日内反复触发或重启也只完成一次。睡眠、离线或未发布时保持等待，恢复后检查当天。
- 外接屏离线时，其他屏幕不会收到自动应用。切回手动后，已在获取中的自动任务不能提交。
- 原图仍由实际应用动作获取。用户永久归档和现有手动操作保持独立。

[Apple 后台服务](https://developer.apple.com/documentation/servicemanagement/smappservice) · [Apple 用户级 Launch Agent](https://developer.apple.com/documentation/servicemanagement/smappservice/agent(plistname:)) · [Apple 应用组](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.application-groups)
