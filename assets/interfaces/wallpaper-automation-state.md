# 壁纸自动更换状态契约

主 App 写入用户选择与目标显示器。后台代理读取选择，并写入当天的自动应用结果。两者使用同一个 macOS App Group。状态文件为 wallpaper-automation-v1.json，协调锁为 wallpaper-automation.lock。锁文件保持固定名称，状态文件通过原子替换发布。

| 字段 | 生产方 | 语义 |
| --- | --- | --- |
| schemaVersion | 共享状态存储 | 整数 1。不可识别版本停止自动应用，保留磁盘状态。 |
| mode | 主 App | manual 或 daily。状态不存在时默认为 manual。 |
| generation | 主 App | 模式或目标发生变化时更新的 UUID。代理在应用前复核它。 |
| displayUUID | 主 App | 启用自动时窗口所在显示器的 CoreGraphics UUID。自动模式必填。 |
| lastAppliedDate | 后台代理 | 最近一次系统确认成功的北京时间推荐日，使用 yyyy-MM-dd。 |
| currentAttempt | 后台代理 | 选填。含推荐日、Bing 图片标识、目标屏幕及 applying 或 uncertain。用于恢复可能已经提交的应用。 |
| feedback | 后台代理 | 等待当天推荐、目标屏幕暂不可用、失败、已应用或结果待确认。授权状态由主 App 直接查询 SMAppService。 |

进程内消息、便于测试的替身及 App Group 标识配置均遵循这份契约。共享目录失效或状态无法读取时，代理停止自动应用。UHD 网络传输发生在锁外。实际写系统墙纸时，两个进程用同一把锁串行提交。代理持锁复读模式、generation、当日完成记录和屏幕身份。共享容器不可用时，后台停止自动应用，主 App 仍可手动应用。主 App 切回手动时通过同一把锁提交模式，确认后更新界面。未知结果同日保守处理，避免重放可能已经完成的墙纸操作。
