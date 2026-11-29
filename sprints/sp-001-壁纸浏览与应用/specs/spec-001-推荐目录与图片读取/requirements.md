# spec-001 推荐目录与图片读取

覆盖首版的最新推荐与历史目录数据，以及浏览、试用、应用和下载共用的图片读取。架构基线见[技术架构](../../../../architecture/architecture.md)、[数据模型](../../../../architecture/data-model.md)和[运行架构](../../../../architecture/runtime.md)。外部字段、来源与对照样本以[壁纸来源契约](../../../../assets/interfaces/wallpaper-sources.md)为准。

## 架构落地边界

### 进入状态

Sprint 001 产品范围已确认。项目只有 SpecRocket 骨架和原型，应用工程、模型、网络适配和本地数据均待实现。本规格无上游 spec。

### 本规格实现程度

- 建立原生 macOS 14 App 与 XCTest 工程。工程入口提供最小可构建窗口，承载后续窗口实现。
- 从 Bing 官方近期目录读取最新推荐，从中国区月度 JSON 读取历史。按同一推荐日模型解析、合并和排序，提供缓存与来源状态。
- 从受信 Bing 入口获取缩略、浏览及 UHD JPEG。实现格式与像素验证、原始字节缓存和相同请求合并。

### 退出状态

共享 scheme 能构建并运行目录及图片测试。应用层可通过真实服务获取最新目录、历史月份及对应档位的图像资产。调用者能区分空目录、部分结果、缓存降级、来源失败和原图不可用。

### 临时实现与收口责任

最小工程窗口由 `spec-002` 替换为浏览窗口。网络夹具和本地临时目录仅用于测试。真实目录和图像适配器由本规格实现，`spec-002` 接入正式浏览窗口，`spec-003` 完成系统操作装配。

## 局部实现

- 领域类型为 `WallpaperDate`、`WallpaperID`、`Wallpaper`、`CatalogPage`、`WallpaperVariant` 和 `WallpaperAsset`。可用结果携带来源状态与是否有缺口；完全失败提供有类型的可恢复错误。
- `BingRecentSource` 和 `MonthlyArchiveSource` 共用最小字段解码映射。逐条拒绝无效日期及标识，历史日期需属于查询月份。近期有效记录优先，同一天合并后按日期降序。最新查询排除尚未到达的中国区推荐日。
- `CatalogService` 为各来源保留最后有效快照。月度来源失败时保留该月缓存与近期覆盖结果。零有效记录的异常响应不覆盖可用快照。
- `BingImageProvider` 通过 `URLSession` 下载到暂存文件。响应地址、JPEG 格式与完整性验证先于发布。缩略图及浏览图做精确的档位尺寸检查，UHD 校验遵循来源契约；已有有效缓存按图片标识和变体复用。
- 相同键共享进行中的请求。界面取消只解除本次订阅，仍有消费者的共享下载继续。缓存按架构定义的版本目录存放，加载失败允许重新获取。

## 提供给下游的 Context Contract

```text
WallpaperID = (market: zh-CN, date: WallpaperDate)，WallpaperDate 为北京时间公历日
Wallpaper = id + imageID + 可选 title、copyright
WallpaperCatalog.latest() async throws -> CatalogPage
WallpaperCatalog.history(year: Int, month: Int) async throws -> CatalogPage
CatalogPage = 降序 wallpapers + fresh/stale/partial 状态 + 缺口信息
WallpaperVariant = thumbnail | browse | uhd
WallpaperImageProvider.asset(for: Wallpaper, variant: WallpaperVariant) async throws -> WallpaperAsset
WallpaperAsset = 已验证 JPEG 的 localURL、imageID、variant 和像素尺寸
JPEGValidator 可校验已有本地 JPEG，UHD 的标准见来源契约
网络或缓存失败支持重试；UHD 原图不可用具有单独错误
```

## 验收条件

- 样本中布拉格记录归到 2026-11-28，10 月 31 日与 11 月 1 日分别归入各自月份。官方重叠数据优先，历史缺口仍可辨识。
- 缓存降级、来源失败和取消不会将旧数据误报为刚刷新结果。缓存失效后允许重试。
- 4K URL 使用 Bing 图像标识构造。缩放 URL、HTTP 或外部主机重定向、损坏 JPEG、尺寸错配及小图冒充 UHD 均有边界测试。验证成功的 UHD 保持原始字节。
