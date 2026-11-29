# spec-004 实现计划

文件路径相对 apps/BingWallpaperLight，除表中注明的项目根目录文档。

| 顺序 | 文件 | 实现与验证 |
| --- | --- | --- |
| 1 | 项目根目录 architecture/architecture.md、data-model.md、runtime.md、adrs/adr-0003-一键启用每日自动.md | 评审固定目录的沙盒读写边界，沿用已发布的 LaunchAgent 注册方式。 |
| 2 | Sources/System/WallpaperAutomationState.swift、Tests/WallpaperAutomationStateTests.swift | 实现版本化的共享状态、原子替换、事务锁和关闭自动时的模式栅栏。无共享目录时报告能力不可用。 |
| 3 | Sources/System/DailyWallpaperScheduler.swift、Sources/System/DesktopWallpaperApplier.swift、Sources/System/UHDFilePublication.swift、Sources/System/DesktopDisplayTarget.swift、Sources/System/WallpaperArchive.swift、Sources/Presentation/DisplayContext.swift、Tests/DailyWallpaperSchedulerTests.swift | 复用并按需抽出桌面应用及原图文件能力供两个 target 使用。实现当天识别、去重、重试、唤醒、显示器解析和在提交前防止模式切换竞态。保持上游公开调用契约。 |
| 4 | Sources/Agent/BingWallpaperLightAgent.swift、Sources/Agent/WallpaperAgentInstallation.swift、Sources/App/BingWallpaperLight.entitlements、Sources/App/Info.plist、BingWallpaperLight.xcodeproj/project.pbxproj | 将代理 target 作为后台助手 App 嵌入，移除应用组配置。助手只管理本用户的目录和自身 LaunchAgent。 |
| 5 | Sources/App/BingWallpaperLight.entitlements、Sources/App/BingWallpaperLightApp.swift、Sources/Presentation/DailyWallpaperControls.swift、Sources/Presentation/WallpaperAutomationAccess.swift、Tests/DailyWallpaperControlsTests.swift | 仅放行固定状态目录，自动模式直接访问。首次点击先准备目录再提交所选模式。简化控制器和测试，权限不足仅提示对应的系统操作。 |
| 6 | 上述文件及共享测试 scheme | 构建、XCTest 与真实登录会话验收。测试退出主 App、再次登录、多屏、系统取消授权及切回手动。 |

检查和重试默认间隔为 15 分钟。成功后等到下一个北京时间推荐日；在注册成功、重新登录、唤醒及显示器配置变化时可提前检查。每个用户会话内后台任务保持单实例。

主 App 与助手使用临时签名。用下载后打开的通用 DMG 验证全新用户一次点击、系统拒绝及重试、v0.3.0 升级、退出主 App 后实际换图及切回手动立即停止。

主 App 通过共享状态提交启停请求，Launch Services 在沙盒内启动助手时无需传参。助手处理与当前世代匹配的请求并报告系统状态。
