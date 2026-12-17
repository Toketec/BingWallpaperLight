# BingWallpaperLight 技术架构

## 一、系统上下文

BingWallpaperLight 在 `apps/BingWallpaperLight/` 交付原生 macOS 窗口应用和同包内的用户级自动更换代理，最低支持 macOS 14。SwiftUI 负责浏览窗口，AppKit 负责全屏试用窗口、目录选择、访达定位及系统墙纸。应用直接读取 Bing 近期目录和第三方中国区历史元数据，图片由 Bing CDN 提供。依赖方向如下。

## 二、模块与职责

| 模块 | 实现位置（相对应用根目录） | 责任 |
| --- | --- | --- |
| 应用装配 | `Sources/App/` | 启动时装配真实依赖，为应用窗口提供操作入口。 |
| 领域模型 | `Sources/Domain/` | 定义推荐日期、图片标识、目录结果与图片读取接口。 |
| 推荐与图片 | `Sources/Data/` | 外部响应规范化、官方与历史记录合并、Bing 图片下载与缓存。 |
| 窗口与试用 | `Sources/Presentation/` | 管理选图和操作反馈，将所选图片按同一裁切规则呈现在目标屏幕。主窗口状态由主线程持有。 |
| 显示器与目标 | `Sources/System/DesktopDisplayTarget.swift`、`Sources/Presentation/DisplayContext.swift` | 规范化系统显示器和镜像组，保存当前窗口选择，按稳定身份解析操作目标。 |
| 归档与桌面 | `Sources/System/` | 分别负责写入用户目录和应用管理的桌面图片，通过 AppKit 与系统交互。 |
| 每日自动更换 | Sources/Agent/、Sources/System/ | 由用户级 Launch Agent 按推荐日后台更新指定屏幕。共享状态提供停止与去重边界。 |

## 三、模块拓扑与依赖方向

```mermaid
flowchart LR
    UI[SwiftUI 浏览窗口] --> VM[窗口状态和用户操作]
    VM --> Catalog[推荐目录]
    VM --> Images[图片读取]
    VM --> Preview[AppKit 全屏试用]
    VM --> Archive[下载留存]
    VM --> Desktop[桌面应用]
    Catalog --> Feed[Bing 近期目录]
    Catalog --> History[中国区历史元数据]
    Images --> CDN[Bing CDN]
    Archive --> Images
    Archive --> Folder[用户授权归档目录]
    Desktop --> Images
    Desktop --> AppKit[NSWorkspace]
    UI --> Displays[显示器快照与当前选择]
    Displays --> DisplaySystem[AppKit 和 Core Graphics]
    UI --> Preferences[专用状态目录中的模式与目标]
    Agent[每日代理] --> Preferences
    Agent --> Catalog
    Agent --> Desktop
```

## 四、核心调用链路

- **浏览**。打开窗口优先选择 Bing 中国区最新的可用记录。浏览历史按北京时间推荐月份查询，与近期记录合并。列表请求服务端缩略图，选图与全屏试用共用浏览图。UHD 下载由应用与永久留存操作触发。异步响应必须与当前月份和所选图片匹配。
- **显示器选择**。主窗口按 macOS 的排列绘制可选屏。默认跟随窗口所在屏；用户显式选定后，以其 Core Graphics UUID 保持选择，直到重选。窗口移动和系统屏幕变化会重新计算有效目标。
- **试用**。浏览图加载后，通过独立 AppKit 窗口在所选屏幕做居中填充裁切。点击退出或按 Esc 回到原窗口、选图和焦点；该操作只产生窗口内状态。
- **应用**。点击时捕获选图和目标显示器 UUID，准备经验证的 UHD 文件并放入应用管理的持久目录，复核目标仍可用后在主线程调用 `NSWorkspace.setDesktopImageURL`。同一 UUID 的写操作串行化，目标离线时提示重选。裁切使用比例缩放并允许裁边，与试用画面一致。
- **每日自动**。点击模式按钮时捕获一个有效目标。经系统允许后，代理在主 App 退出时仍按北京时间处理当天推荐。主 App 与代理串行提交墙纸调用，切回手动与自动的最终副作用由同一把跨进程锁协调。
- **下载**。点击后使用授权目录，优先复用同日有效原图。下载经验证后以同目录临时文件原子提交，成功后允许在访达定位。应用、下载分别反馈成功或失败。

## 五、跨模块机制

目录、图片读取和系统操作以领域协议接线。主 App 与每日代理共享自动换图状态，并通过同一把跨进程锁串行提交系统墙纸调用。

## 六、架构约束

- Bing 与 Zhu-junwei 历史存档分别是近期目录与历史元数据的生产方，本应用是消费方。字段、兼容策略与来源验证见[壁纸来源契约](../assets/interfaces/wallpaper-sources.md)。
- 应用负责生成永久归档文件，Finder、用户及其他本地工具直接读取。文件名、权限与写入规则见[归档文件契约](../assets/interfaces/wallpaper-archive-files.md)。
- Apple 定义 AppKit 的系统调用契约。应用持有文件生命周期和屏幕选择，macOS 持有实际桌面墙纸状态。调用以 [NSWorkspace API](https://developer.apple.com/documentation/appkit/nsworkspace/setdesktopimageurl(_:for:options:)) 为准。
- 同进程模块以领域协议与 Swift 类型协作。目录、图像和系统操作的测试替身使用正式协议。
- 主 App 与每日代理的共享状态和文件锁以[自动更换状态契约](../assets/interfaces/wallpaper-automation-state.md)为准。

## 七、当前兼容与例外

最低支持 macOS 14。主 App 受 App Sandbox 约束，用户级代理在登录会话运行。应用与代理的部署边界见[运行架构](runtime.md#四受支持的部署形态)。

## 八、技术选择

SwiftUI 管理浏览窗口，AppKit 提供预览和系统交互，Core Graphics 提供稳定显示器身份。

## 九、实现切片

`spec-001` 提供真实数据端，`spec-002` 交付窗口与试用，`spec-003` 实现归档和桌面适配，`spec-004` 交付自动模式与后台代理。`spec-005` 接入显示器示意图，统一试用、桌面应用和每日自动的选屏入口。
