# spec-003 实现计划

| 顺序 | 文件 | 实现与验证 |
| --- | --- | --- |
| 1 | `Sources/System/ArchiveFolderAccess.swift`、`Sources/App/BingWallpaperLight.entitlements`、`Tests/ArchiveFolderAccessTests.swift` | 启用用户选择读写和应用范围书签。使用主线程 `NSOpenPanel` 请求授权。解析和更新安全作用域书签，成对打开和关闭访问。书签由 `UserDefaults` 管理。覆盖首次授权、取消、失效及重授权。 |
| 2 | `Sources/System/WallpaperArchive.swift`、`Tests/WallpaperArchiveTests.swift` | 按文件契约生成目标名，先验证既有普通文件。缺失时取 UHD，复制到同目录临时文件，以排他方式原子发布。竞争者重新验证已发布文件，错误移除本次临时文件。访达定位时验证回执仍在有效授权目录。 |
| 3 | `Sources/System/DesktopWallpaperApplier.swift`、`Tests/DesktopWallpaperApplierTests.swift` | 准备应用支持目录中的 UHD 持久文件。为目标屏幕串行执行，重新按目标标识查找 `NSScreen`，以比例缩放和允许裁边调用系统 API。通过替身覆盖断屏、失败、重试及文件生命周期。 |
| 4 | `Sources/App/BingWallpaperLightApp.swift`、`Sources/Presentation/GalleryView.swift`、`BingWallpaperLight.xcodeproj/project.pbxproj`、`Tests/GalleryModelTests.swift` | 将真实归档与桌面适配注入 `WallpaperActions`，接通归档反馈与在访达显示，对成功、复用、取消和失败验证 UI。 |
| 5 | 本规格所列文件 | 执行共享 scheme 的 XCTest，在 macOS 14 或更高版本的测试桌面验收真实墙纸、授权、跨月图片与重启路径。 |

路径相对 `apps/BingWallpaperLight/`。沿用 `001` 构建与测试配置。

## 逻辑与恢复

- 归档目录授权覆盖一次文件事务。书签缺失时弹出目录选择；失效时尝试刷新，无法访问再请求授权。对书签重新选目录、Finder 定位和并行写入，使用同一授权对象，回执打开前检查文件仍存在。
- 现有文件通过 `JPEGValidator` 复验。原子提交要求开启同目录临时文件和禁止覆盖的提交语义。文件系统无法完成该语义时返回保存失败，保留原文件与重试能力。
- 应用以点击时屏幕标识为准。准备文件耗时期间目标屏幕被拔出，复核时报告失败，其他屏幕不接收该操作。成功后保持应用管理的文件可读。
- 正式装配使用真实 AppKit 和文件复制路径。自动化测试注入系统调用、目录和下载替身。系统墙纸持久性和实际多显示器行为由手工验证。

[归档文件契约](../../../../assets/interfaces/wallpaper-archive-files.md) · [App Sandbox 文件访问](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) · [NSWorkspace 桌面图片调用](https://developer.apple.com/documentation/appkit/nsworkspace/setdesktopimageurl(_:for:options:))
