# spec-001 实现计划

| 顺序 | 文件 | 实现与验证 |
| --- | --- | --- |
| 1 | `BingWallpaperLight.xcodeproj/project.pbxproj`、`BingWallpaperLight.xcodeproj/xcshareddata/xcschemes/BingWallpaperLight.xcscheme`、`Sources/App/BingWallpaperLightApp.swift`、`Sources/App/BingWallpaperLight.entitlements` | 创建 macOS App 与 XCTest targets、共享 scheme、自动生成 Info.plist、最小窗口及 App Sandbox 出站访问，用共享 scheme 构建。 |
| 2 | `Sources/Domain/Wallpaper.swift`、`Sources/Domain/WallpaperCatalog.swift`、`Sources/Domain/WallpaperImageProvider.swift`、`Tests/WallpaperDateTests.swift` | 固化日期、标识、结果、错误和协议。测试日期合法性、跨月与北京时间边界。 |
| 3 | `Sources/Data/CatalogSources.swift`、`Sources/Data/CatalogService.swift`、`Sources/Data/WallpaperCache.swift`、`Tests/CatalogServiceTests.swift`、`Tests/Fixtures/CatalogSamples.json` | 解码两个来源，写入按来源和月份缓存，完成冲突优先级、缓存降级与错误分类测试。夹具保留来源契约中的已核实字段并包含坏记录。 |
| 4 | `Sources/Data/BingImageProvider.swift`、`Sources/Data/JPEGValidator.swift`、`Tests/BingImageProviderTests.swift`、`Tests/URLProtocolStub.swift` | 使用规范 URL 和受限重定向获取图像。从文件验证，再原子发布；测试三个档位、尺寸错配、截断、同键并发和失败重试。测试用 JPEG 可由 ImageIO 在临时目录生成。 |
| 5 | 本规格所列文件 | 执行测试并抽样验证正式 Bing 和档案请求。导出 Context Contract 给 `002` 和 `003`。 |

表中代码路径均相对 `apps/BingWallpaperLight/`。使用 Xcode 16 或更高版本、Swift 5 语言模式、macOS 14 deployment target。项目以系统框架实现；测试用本地夹具与 `URLProtocolStub`，生产代码用真实 URLSession。不需要数据库迁移。

出站请求设定有限超时，图片传输的总期限允许完整 UHD 下载。一次用户操作最多尝试两个已验证的 Bing 入口，终止条件和错误类型应一致。资料交换与验证以[壁纸来源契约](../../../../assets/interfaces/wallpaper-sources.md)为准。

```sh
xcodebuild -project apps/BingWallpaperLight/BingWallpaperLight.xcodeproj -scheme BingWallpaperLight -destination 'platform=macOS' test
```

`002` 通过窗口入口接入真实目录与图片服务，`003` 补齐正式系统操作装配。网络夹具只加入测试 target。
