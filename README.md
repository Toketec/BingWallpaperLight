# BingWallpaperLight

<img src="apps/BingWallpaperLight/Sources/App/Resources/AppIcon.png" alt="BingWallpaperLight 应用图标" width="128" />

轻量的 macOS 必应壁纸浏览器。查看 Bing 中国区的最新推荐和历史壁纸，全屏试用，或一键应用到当前窗口所在的屏幕。喜欢的图片可下载为 4K 原图，并在访达中打开。

## 安装

1. 从 [GitHub Releases](https://github.com/Toketec/BingWallpaperLight/releases/latest) 下载 DMG。
2. 打开磁盘映像，把 **BingWallpaperLight** 拖到「应用程序」。
3. 打开应用并选图。首次点击「下载」时，选择用来保存原图的文件夹。

系统要求为 macOS 14 或更新版本。通用安装包支持 Apple 芯片和 Intel Mac。发行包使用临时签名（ad hoc），未做 Apple 公证。

v0.2.0 的安装包支持手动换壁纸。每日自动换壁纸需要具备应用组授权的签名版本。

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
| 每日自动换壁纸 | 后台代码已实现，待正式签名与真机验收 |
| 多显示器和目录授权真机签收 | 待完成 |

产品与技术说明见 [docs](docs/)、[architecture](architecture/) 和 [首个 Sprint](sprints/sp-001-壁纸浏览与应用/)。

## 许可

项目采用 [MIT 许可证](LICENSE)，并保留 SpecRocket 项目骨架的版权声明。Bing 壁纸的版权归原权利人所有。
