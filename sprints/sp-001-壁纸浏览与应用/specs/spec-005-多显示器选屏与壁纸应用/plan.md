# spec-005 实现计划

以下代码路径相对 `apps/BingWallpaperLight/`。现有共享 scheme 构建主 App、代理和测试目标。

| 顺序 | 文件 | 实现与验证 |
| --- | --- | --- |
| 1 | `Sources/System/DesktopDisplayTarget.swift`、`Tests/DesktopWallpaperApplierTests.swift`、`Tests/DailyWallpaperSchedulerTests.swift`、`Tests/GalleryModelTests.swift` | `DisplayTarget` 保存 `displayID` 和非可选 `persistentID`；测试用显式 UUID 构造。将 `NSScreen` 枚举和镜像归并共享给主 App 与代理。查询时以镜像源归并软件镜像，再以硬件镜像主屏归并硬件镜像；以 AppKit 的可用代表屏构建快照。 |
| 2 | `Sources/Presentation/DisplayContext.swift`、新增 `Sources/Presentation/DisplayPickerView.swift`、`BingWallpaperLight.xcodeproj/project.pbxproj`、新增 `Tests/DisplayContextTests.swift` | 把显式选择、窗口默认目标、断屏状态和屏幕列表放在 `DisplayContext`。为主窗口接线两类系统事件。用并集宽高约束统一缩放，转换横纵坐标，通过按钮绘制显示器浮层。新文件加入 app 或测试 target。 |
| 3 | `Sources/Presentation/GalleryView.swift`、`Sources/Presentation/GalleryModel.swift`、`Sources/Presentation/WallpaperActions.swift`、`Sources/Presentation/FullscreenPreviewController.swift`、`Sources/System/DesktopWallpaperApplier.swift`、`Tests/GalleryModelTests.swift`、`Tests/DesktopWallpaperApplierTests.swift` | 在两种窗口宽度布局中接入目标入口。试用与应用捕获选屏快照。`GalleryModel.apply(to:displayName:)` 捕获名称反馈，`WallpaperActions` 保留原调用，应用结果记录目标名。应用队列改按 UUID 索引，提交前重查屏幕。更新相关错误提示和断屏退出反馈。 |
| 4 | `Sources/Presentation/DailyWallpaperControls.swift`、`Sources/System/WallpaperAutomationState.swift`、`Sources/System/DailyWallpaperScheduler.swift`、`Tests/DailyWallpaperControlsTests.swift`、`Tests/WallpaperAutomationStateTests.swift`、`Tests/DailyWallpaperSchedulerTests.swift` | 每日自动入口同时传递捕获的目标 UUID 和是否为显式选择，待授权的默认重试继续绑定原目标。将成功屏幕 UUID 随日期写入，保留 v1 旧记录和依据日期去重的行为。完成目标变更、锁内复核与结果提示测试。 |
| 5 | 上述文件和共享测试 scheme | 运行构建及 XCTest。验证真实双屏、三屏、纵向外接屏、同名屏、镜像和插拔。验证日更后台仍可独立运行以及失去目标时的行为。 |

地图在正宽高的全局点坐标并集上计算。同一比例 `min(可用宽/并集宽, 可用高/并集高)` 用于每块屏幕，子框左上坐标取 `(frame.minX-union.minX, union.maxY-frame.maxY)` 后缩放。容器内居中，负坐标与旋转屏使用同一逻辑。

升级直接解码原 `wallpaper-automation-v1.json`。首次写入 `lastAppliedDisplayUUID` 时一起保存成功日期。日期尚未换日但已有完成值时保留原值，反馈依据记录的目标 UUID 和现绑定目标决定。应用沙盒、LaunchAgent 标签、状态文件位置、归档文件和推荐读取接口沿用当前构建。
