# spec-003 永久下载与桌面应用

覆盖首版一键应用、4K 原图永久留存和端到端装配。应用文件的生命周期见[数据模型](../../../../architecture/data-model.md)，文件名、兼容与提交规则以[归档文件契约](../../../../assets/interfaces/wallpaper-archive-files.md)为准。

## 架构落地边界

### 进入状态

`spec-001` 已交付真实 Bing UHD 文件读取和 JPEG 校验能力。`spec-002` 已交付真实浏览、全屏试用、窗口屏幕上下文和操作注入点。系统适配可以在上述契约冻结后先实现，正式装配需要两个上游都达到退出状态。

### 本规格实现程度

- **下载**。首次写入使用目录选择器授权，支持选择或创建 `bing wallpaper`，保存应用范围的安全作用域书签。后续可复用有效授权；目录移动、删除或权限失效时提供重新授权入口。
- **留存**。按日期命名并复用已有的有效 4K 原图；同名无效文件反馈冲突。没有文件时从正式 UHD 服务获取，写入同目录临时文件并排他提交。成功后可在访达定位。取消目录选择结束本次操作。
- **应用**。捕获点击时的选图和目标屏幕，准备经验证的 UHD 并保存到应用支持目录。按固定屏幕身份复核当前 `NSScreen`，在主线程调用 `NSWorkspace.setDesktopImageURL`，使用与试用一致的居中填充裁切。屏幕断开时为当前操作反馈失败。
- **接线**。通过真实依赖兑现 `WallpaperActions`。应用和下载反馈独立，捕获点击时的选图。历史图片无 UHD 时保留已加载的浏览内容，准确反馈原图不可用。

### 退出状态

原生窗口可对真实最新或历史选图全屏试用、改变窗口所在屏幕的桌面墙纸及保存 4K 原图。应用退出或缓存清理后，系统仍可读取所需文件。重新启动后可继续使用已授权的归档目录。用户可区分完成、复用、取消和失败。

### 临时实现与收口责任

生产窗口移除 `002` 预留的未装配状态，注入真实归档与桌面操作。目录授权、图片服务和系统调用的同契约替身限于 XCTest。整体验收由本规格完成。

## Context from Dependencies

```text
001 WallpaperImageProvider.asset(for: wallpaper, variant: .uhd) async throws -> WallpaperAsset
001 WallpaperAsset 提供完整且已验证的 UHD JPEG 本地引用，JPEGValidator 供归档复用
001 WallpaperID 绑定市场与中国区推荐日，Wallpaper.imageID 绑定实际图像
002 WallpaperActions.apply(wallpaper, target: DisplayTarget) async throws
002 WallpaperActions.download(wallpaper) async throws -> ArchiveReceipt
002 WallpaperActions.reveal(receipt: ArchiveReceipt) async throws
002 ArchiveReceipt 含壁纸身份、文件 URL 及 saved/reused
002 DisplayTarget 捕获窗口所在屏幕标识，系统适配调用前按该标识解析 NSScreen
```

## 验收条件

- 真机上一键应用只作用于点击时的窗口所在屏幕，离开窗口、重启应用及清理浏览缓存后，桌面仍持有所应用图片。
- 下载保留经验证的 Bing UHD 字节，可用访达打开。离线重复保存有效已有文件时可直接复用。
- 重启授权、取消选择、权限失效、同名冲突、并发保存及中断都能给出独立、可恢复反馈，已有文件保持可用。
- 完成 Sprint 全部端到端路径，包括一张近期与一张跨月历史样本。
