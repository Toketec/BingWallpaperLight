# spec-005 多显示器选屏与壁纸应用

## 架构落地边界

- **基线**。依照[冲刺功能](../../docs/SPRINT-features.md)、[多屏原型](../../docs/prototypes/prototype.html)和[当前架构](../../../../architecture/architecture.md)，最低支持 macOS 14。系统负责显示模式、排列和最终桌面状态。
- **进入状态**。主 App 从窗口取得一个显示器。试用通过独立 AppKit 窗口展示，应用和后台代理可通过 `DisplayTarget` 对指定屏幕调用 `NSWorkspace`。
- **实现程度**。获取当前显示器，绘制可点击的示意图。为试用、手动应用和显式启用每日自动提供同一选屏入口，处理连接变化与断屏。每日自动绑定一个目标。
- **退出状态**。一次会话内可以依次为各屏幕应用不同图片，控件显示实际目标和结果。有效目标改变后，可重新试用或执行应用；后台绑定由用户明确提交。

## Context from Dependencies

- 001 · `WallpaperImageProvider` 提供已验证的浏览图和 UHD。浏览图继续用于试用，真正应用时请求 UHD。
- 002 · `GalleryView` 保持选图，`FullscreenPreviewController.present(_:on:returningTo:onDismiss:)` 在可解析的 `DisplayTarget` 上呈现浏览图。
- 003 · `WallpaperActions.apply(_:target:)` 将 UHD 交给 `DesktopWallpaperApplier`。`NSWorkspace` 仅接收解析出的目标 `NSScreen`。
- 004 · `WallpaperAutomationStore.choose(_:display:updatingBackground:)` 持锁更新模式和目标 UUID，`DailyWallpaperScheduler` 在提交前复核该目标和世代。此规格负责路由和反馈兼容。

## 本地显示器与选择模型

1. 读取 `NSScreen.screens`，从 `NSScreenNumber` 取得当前 `CGDirectDisplayID`，以 `CGDisplayCreateUUIDFromDisplayID` 得到稳定 UUID。`DisplayTarget` 在构造时取得并保存 UUID。`resolve()` 按该 UUID 重新查询当前可用屏幕。
2. 以 `NSScreen.localizedName` 和 `frame` 提供名称及全局点坐标。用 Core Graphics 的镜像源和硬件镜像主屏归并镜像成员，可选代表屏须具有唯一 UUID。一块独立屏在等待提交时变为非代表成员，视作原目标暂不可用。扩展模式恢复后可再次解析该 UUID。主显示器由 `CGMainDisplayID()` 确定。
3. `DisplayOption` 包含目标、显示名、坐标和主屏标识。重复显示名按示意图从上到下、从左到右追加编号，UUID 在同坐标时用于稳定排序。组内镜像同步由 macOS 执行。
4. `DisplayContext` 在窗口会话中区分默认目标和显式 UUID。默认目标跟随窗口屏幕，显式选择跨选图、移动窗口、旋转及断开重连保留。当前目标断开时显示「请选择显示器」，保留原 UUID 供重连恢复，点选其他屏幕后以新选择为准。窗口尚未取得有效屏幕时等待窗口就绪。
5. 首次窗口装配时读取快照。`NSWindow.didChangeScreenNotification` 更新窗口默认目标，`NSApplication.didChangeScreenParametersNotification` 刷新屏幕快照。所有 AppKit 查询和视图状态更新在主线程执行，窗口移除时清理观察。

## 界面与操作

- 「目标」入口位于现有「应用」旁，显示目标名称。点按展开 SwiftUI 浮层。用屏幕矩形并集和统一比例绘制小屏幕，纵坐标从 AppKit 左下原点转换为视图左上原点。小屏幕本身是可通过键盘操作的按钮，名称和高亮共同标识选中项。浮层容纳多屏图，详情页保持现有滚动条显示设置。选中后收起并将焦点返回入口。
- 在用户点击「试用」或「应用」时取得一个新鲜的目标快照并捕获当前图片。试用使用目标屏幕的 `frame` 与填充方式。屏幕断开后关闭试用、恢复窗口焦点并提示重选。
- 手动应用按稳定 UUID 对同一屏幕的写入串行化。UHD 准备后，在最终提交前按捕获的 UUID 解析一次有效 `NSScreen`；没有目标时提示重选。应用中切换选图或选屏不会改变在途请求。成功反馈显示点击时的目标名称。
- 点击「每日自动」时明确绑定当前有效目标。若后台授权待完成，依据默认窗口得到的重试沿用已绑定 UUID；用户显式选择了另一个有效屏幕并再次点击时，更新绑定。单独点选示意图、窗口移动、日常浏览和打开系统设置都不提交后台目标。无有效新目标时保持已有绑定，展示重选提示或现有授权指引。「仅手动」可独立停止后台。
- 自动模式在同一北京时间推荐日最多成功一次。已成功后重新绑定，以新目标为后续推荐日的目标。未完成时由原调度节奏在新目标检查。上一个目标的在途操作继续受世代及屏幕复核保护。应用报告已完成的推荐日时，目标一致显示「今日壁纸已自动更换」；目标不同或旧记录归属未知时，说明下个推荐日将按所选屏幕更新。

## 数据与兼容

窗口显式选屏保存于会话。共享状态在 schemaVersion 1 增加选填的 `lastAppliedDisplayUUID`，仅代理在记下成功或确认恢复成功时与 `lastAppliedDate` 一起原子更新。模式、当前目标和当日完成值均保留，旧记录缺省时仍用原日期去重。[跨进程状态契约](../../../../assets/interfaces/wallpaper-automation-state.md)

## 收口与验收边界

系统拓扑是真实来源，测试使用预设坐标、UUID 和枚举结果。已连接两块以上扩展屏时，分别给两块屏应用不同图片，并核对其他屏幕无写入。热插拔、纵向屏、镜像组、断屏的在途提交、明确的后台重绑及旧状态文件兼容均由本规格收口。示意图展示系统当前排列，实际显示设置由 macOS 管理。

[Apple 的镜像源查询](https://developer.apple.com/documentation/coregraphics/cgdisplaymirrorsdisplay(_:))
