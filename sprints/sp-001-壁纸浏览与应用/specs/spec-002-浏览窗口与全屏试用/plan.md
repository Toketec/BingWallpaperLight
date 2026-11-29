# spec-002 实现计划

| 顺序 | 文件 | 实现与验证 |
| --- | --- | --- |
| 1 | `Sources/Presentation/GalleryModel.swift`、`Tests/GalleryModelTests.swift` | 建立主线程窗口状态和异步任务管理，处理默认选中、切换月份与图像、错误恢复及旧响应。用同协议替身验证状态。 |
| 2 | `Sources/Presentation/GalleryView.swift`、`Sources/App/BingWallpaperLightApp.swift`、`BingWallpaperLight.xcodeproj/project.pbxproj` | 实现原生侧栏、历史年月选择、选图详情、空与加载状态，装配 `001` 的真实数据服务。按 Sprint 原型手工核对。应用图标从 App/Resources/AppIcon.icns 打包，由 App/Info.plist 声明，源图保存在资源目录。 |
| 3 | `Sources/Presentation/DisplayContext.swift`、`Sources/Presentation/FullscreenPreviewController.swift` | 从主窗口 AppKit 上下文获取屏幕。用独立可接收键盘事件的无边框窗口展示居中填充图片，处理 Esc、按钮退出和窗口焦点恢复。人工验证两种显示器比例。 |
| 4 | `Sources/Presentation/WallpaperActions.swift`、`Sources/Presentation/GalleryModel.swift`、`Sources/Presentation/GalleryView.swift`、`Tests/GalleryModelTests.swift` | 声明可注入操作接口，绑定按钮与单独反馈。用替身验证成功、失败和选图变化，确认正式系统适配可直接注入。 |

路径相对 `apps/BingWallpaperLight/`。沿用 `001` 的 Xcode、deployment target、测试 scheme 和同一主应用。旧月份与选图任务通过可取消任务和请求身份校验管理。目前窗口持有的 AppKit 对象在主线程读写。

状态和视觉以 [窗口设计](../../docs/prototypes/prototypes.md)为参照。列表使用 CDN 缩略图，选中的详情图片和全屏试用复用同一浏览图。屏幕采集由 `DisplayContext` 统一负责，`003` 保持此目标语义。

`003` 用真实系统实现替换未装配的操作依赖。XCTest 注入的替身留在测试 target。
