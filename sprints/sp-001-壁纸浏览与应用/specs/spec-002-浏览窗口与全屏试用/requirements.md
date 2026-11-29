# spec-002 浏览窗口与全屏试用

覆盖首版最新推荐、历史浏览与全屏试用。设计以 [Sprint 功能](../../docs/SPRINT-features.md)、[窗口原型](../../docs/prototypes/prototypes.md)和[视觉规范](../../../../docs/visual-design.md)为准。落实[单窗口与试用架构](../../../../architecture/architecture.md)。

## 架构落地边界

### 进入状态

`spec-001` 提供可构建 macOS 工程、推荐目录和图片接口。接口冻结后可以用同契约夹具开发，切片退出前连接已实现的真实数据服务。

### 本规格实现程度

- 构建 SwiftUI 原生窗口，默认选中最新的可用推荐。历史提供年月切换及按日期降序选择，展示日期、图片与可用出处。历史行请求 CDN 缩略图，选中详情与全屏试用共用浏览图。
- 反馈加载、空记录、部分历史结果和缓存降级。错误支持用原月份或原选图重试。快速切换时，旧响应保持与发起它的月份或图片绑定。
- 实现独立 AppKit 全屏试用窗口。打开时按所选图和主窗口所在屏幕快照居中填充，退出时恢复选图、列表上下文和入口焦点。
- 定义「应用」「下载」和「在访达显示」的正式操作接入点及反馈状态。每项操作的进度和结果独立关联发起时的图片。

### 退出状态

真实近期及历史数据可在原生窗口浏览。不同屏幕上可打开全屏试用并从按钮或 Esc 退出。快捷键可聚焦及触发主要控件。未装配的系统操作呈禁用状态。

### 临时实现与收口责任

开发与 XCTest 可用 `WallpaperCatalog` 和 `WallpaperImageProvider` 的同协议替身。正式窗口接入真实数据服务。本规格保留未提供系统操作依赖时的禁用状态，由 `spec-003` 注入真实操作并验证正式入口可用。

## Context Contract

```text
上游 WallpaperCatalog.latest() / history(year:month:) -> CatalogPage（async throws）
CatalogPage 提供有序记录、来源状态和缺口；Wallpaper 以 WallpaperID 标识
上游 WallpaperImageProvider.asset(for:variant:) -> WallpaperAsset（async throws），列表用 thumbnail，详情及试用用 browse
窗口及 AppKit 使用 @MainActor；选择和请求各自绑定图片身份
DisplayTarget 记录点击时的窗口所在屏幕标识，可按标识复核当前 NSScreen
WallpaperActions.apply(wallpaper, target: DisplayTarget) async throws
WallpaperActions.download(wallpaper) async throws -> ArchiveReceipt
WallpaperActions.reveal(receipt: ArchiveReceipt) async throws
ArchiveReceipt 含壁纸身份、目标文件 URL 及 saved/reused 结果
窗口提供系统操作的可选注入点，独立管理应用和下载反馈
```

## 验收条件

- 默认展示可用的最新记录，切换过去月份能展示对应真实图片与日期。缺口、离线状态和重试入口可识别。
- 切换月份、点选其他壁纸或退出试用时，不被迟到响应改变当前选图。
- 全屏显示目标窗口所在屏幕，走与桌面应用相同的居中填充规则。退出返回相同选图及触发控件。
- 系统操作同一份窗口通过正式接口接入，禁用状态和独立反馈都可由替身验收。
