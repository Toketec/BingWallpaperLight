# spec-004 实现计划

文件路径相对 apps/BingWallpaperLight，除表中注明的项目根目录文档。

| 顺序 | 文件 | 实现与验证 |
| --- | --- | --- |
| 1 | 项目根目录 architecture/architecture.md、data-model.md、runtime.md、adrs/adr-0001-后台自动更换.md | Step 3 通过后记录主 App、代理及共享状态的新架构边界。 |
| 2 | Sources/System/WallpaperAutomationState.swift、Tests/WallpaperAutomationStateTests.swift | 实现版本化的共享状态、原子替换、事务锁和关闭自动时的模式栅栏。无共享容器时报告能力不可用。 |
| 3 | Sources/System/DailyWallpaperScheduler.swift、Sources/System/DesktopWallpaperApplier.swift、Sources/System/UHDFilePublication.swift、Sources/System/DesktopDisplayTarget.swift、Sources/System/WallpaperArchive.swift、Sources/Presentation/DisplayContext.swift、Tests/DailyWallpaperSchedulerTests.swift | 复用并按需抽出桌面应用及原图文件能力供两个 target 使用。实现当天识别、去重、重试、唤醒、显示器解析和在提交前防止模式切换竞态。保持上游公开调用契约。 |
| 4 | Sources/Agent/BingWallpaperLightAgent.swift、Sources/Agent/BingWallpaperLightAgent.entitlements、Sources/Agent/com.bingwallpaperlight.mac.daily.plist、Sources/App/BingWallpaperLight.entitlements、Sources/App/Info.plist、BingWallpaperLight.xcodeproj/project.pbxproj | 加入签名的代理 target，嵌入主 App，配置同一 App Group 与后台注册清单。先验证签名构建能注册、读写共享状态和注销。 |
| 5 | Sources/App/BingWallpaperLightApp.swift、Sources/Presentation/GalleryView.swift、Sources/Presentation/DailyWallpaperControls.swift、Tests/DailyWallpaperControlsTests.swift | 装配状态与 SMAppService，把两个模式按钮和授权、等待、成功及错误反馈接入窗口。 |
| 6 | 上述文件及共享测试 scheme | 构建、XCTest 与真实登录会话验收。测试退出主 App、再次登录、多屏、系统取消授权及切回手动。 |

检查和重试默认间隔为 15 分钟。成功后等到下一个北京时间推荐日；在注册成功、重新登录、唤醒及显示器配置变化时可提前检查。每个用户会话内后台任务保持单实例。

打包时清单位于 Contents/Library/LaunchAgents，使用相对主 App 的 BundleProgram。App Group 标识由构建配置传给主 App 和代理，避免把签名团队写死在开源仓库。临时签名构建用于自动测试和手动模式。完整后台验证使用同一 Apple 开发团队的签名身份与应用组。macOS 专用应用组可使用团队 ID 前缀，通过 BWL_APP_GROUP_ID 与 BWL_CODE_SIGN_IDENTITY 传入；需要配置描述文件的团队构建可启用 BWL_USE_PROVISIONING_PROFILE。后台流程复用当前的 HTTPS 和代理配置。

临时签名的公开安装包构建时将 `BWL_APP_GROUP_ID` 设为空，并通过 `BWL_APP_ENTITLEMENTS` 和 `BWL_AGENT_ENTITLEMENTS` 指向各自去掉 `com.apple.security.application-groups` 的 entitlements 副本。保留应用沙盒、网络访问和主 App 的文件授权，界面提示每日自动所需的签名条件。
