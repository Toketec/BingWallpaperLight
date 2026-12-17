# BingWallpaperLight

<img src="apps/BingWallpaperLight/Sources/App/Resources/AppIcon.png" alt="BingWallpaperLight 应用图标" width="128" />

轻量的 macOS 必应壁纸浏览器。查看 Bing 中国区的最新推荐和历史壁纸，全屏试用，或一键应用到选中的屏幕。喜欢的图片可下载为 4K 原图，并在访达中打开。

> **SpecRocket 框架版本**：5.3.2
> · [SpecRocket 项目](https://github.com/Toketec/SpecRocket)

## 安装

1. 从 [GitHub Releases](https://github.com/Toketec/BingWallpaperLight/releases/latest) 下载 DMG。
2. 打开磁盘映像，把 **BingWallpaperLight** 拖到「应用程序」。
3. 打开应用并选图。首次点击「下载」时，选择用来保存原图的文件夹。

系统要求为 macOS 14 或更新版本。通用安装包支持 Apple 芯片和 Intel Mac。发行包使用临时签名（ad hoc），未做 Apple 公证。

如果 macOS 在首次打开时显示开发者无法验证，请在「系统设置 → 隐私与安全」确认来源并点击「仍要打开」。[Apple 打开应用说明](https://support.apple.com/zh-cn/102445)

连接多台显示器时，可通过预览区的显示器按钮展开屏幕示意图，选择试用、应用和每日自动换图的目标屏幕。点击「每日自动」即可为所选屏幕启用。如果 macOS 要求后台许可，打开系统设置允许 BingWallpaperLight 后台运行，再次点击「每日自动」。完全退出应用后，登录的 macOS 会话仍可自动换图。点击「仅手动」立即停止自动换图。

## 从源码构建

需要 Xcode 16 或更新版本。在仓库根目录执行：

~~~sh
xcodebuild \
  -project apps/BingWallpaperLight/BingWallpaperLight.xcodeproj \
  -scheme BingWallpaperLight \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  build
~~~

在 Xcode 打开同一个工程也可以直接运行。使用共享的 BingWallpaperLight scheme 执行 XCTest。

## 项目进度

| 功能 | 状态 |
| --- | --- |
| 最新推荐、按月浏览历史 | 已实现 |
| 全屏试用 | 已实现 |
| 应用桌面墙纸、4K 留存和访达定位 | 已实现 |
| 每日自动换壁纸 | 已实现，需授权目录和后台运行 |
| 多显示器识别、选择与独立应用 | 已实现 |

产品与技术说明见 [docs](docs/)、[architecture](architecture/) 和 [首个 Sprint](sprints/sp-001-壁纸浏览与应用/)。

## 许可

项目采用 [MIT 许可证](LICENSE)，并保留 SpecRocket 项目骨架的版权声明。Bing 壁纸的版权归原权利人所有。
