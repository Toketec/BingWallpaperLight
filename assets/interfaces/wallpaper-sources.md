# Bing 中国区壁纸来源契约

## 生产方与消费方

Microsoft Bing 生产近期推荐元数据和图片。Zhu-junwei 的公开档案按月归档 Bing 中国区元数据。BingWallpaperLight 的目录与图片适配器消费两种数据结构，以其可验证字段为准。

| 来源 | 请求 | 消费字段 |
| --- | --- | --- |
| 近期 | `GET https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=8&mkt=zh-CN` | JSON `images[]` 中的 `enddate`、`urlbase`、可选 `title` 和 `copyright`。 |
| 历史 | `GET https://raw.githubusercontent.com/Zhu-junwei/bing-wallpaper-archive/master/{YYYY}/{MM}/all.json` | JSON `images[]` 中的相同字段。请求和有效记录均以中国区推荐月份为准。 |
| 图片 | `GET https://www.bing.com/th?id={imageID}_{variant}.jpg` | 列表缩略图为 `400x240`，选中大图及全屏试用为 `1280x720`，应用桌面和永久下载使用 `UHD`。备选入口为 `https://ts1.tc.mm.bing.net/th`，使用同一标识。 |

## 日期、图片标识与质量

- 日期读取 `enddate`，按 `yyyyMMdd` 严格解析公历后保留为北京时间日历日期。已核实的官方重叠样本中，该字段与 `fullstartdate` 按 UTC 换算的中国区日期一致。两家历史档案的月度记录也按同一日期对齐。
- 从 `urlbase` 的 `id` 取得可验证的中国区 Bing 图片标识，例如 `OHR.VltavaPrague_ZH-CN9898139716`。接受相对 `/th` 或已知 Bing 主机的 `/th` 绝对地址作为标识输入。实际请求由适配器构造为受信 HTTPS，校验重定向目标，忽略来源记录的缩放或压缩参数。
- 缩略及浏览响应必须为对应尺寸的 JPEG。入口失败时可重试同一档位。
- UHD 接收完整且可解码的 JPEG 文件，要求图像宽高至少为 3840 × 2160。验证通过后保留响应原始字节。404、传输中断、格式异常、内容截断或分辨率不足属于原图不可用或获取失败，允许用户重试。较早记录可保留真实元数据；原图可用性取决于 Bing CDN。
- 近期与历史某天冲突时优先采用有效 Bing 近期记录。历史档案补齐近期以外的日期。必需字段异常的记录作为数据缺口处理，容忍未知字段与缺少可选文案。无可信数据的历史日期保留为未知，未来日期可根据北京时间和近期目录识别。对结构变化使用最近有效快照并清晰反馈。

## 样本与兼容验证

- 2026 年 10 月 31 条和 11 月至 28 日 28 条记录，日期及 Bing 图片标识与 npanuhin 的中国区月度数据一致；其中 15 条与 Bing 近期响应重叠一致。
- 跨月对照样本为 2026-10-31 的 `OHR.FrankfurtHalloween_ZH-CN5998782698` 和 2026-11-01 的 `OHR.SchwarzwaldAutumn_ZH-CN6323627599`。布拉格样本为 2026-11-28，官方 `startdate` 是前一日。上述三个样本由 Bing HTTPS 入口返回的 JPEG 文件头均显示 3840 × 2160。2026-01-01 样本在备选入口也显示相同尺寸。
- `spec-001` 固化上述代表性元数据及异常响应为最小测试夹具，以替身验证解析、合并、URL 重建和错误分类，并通过手工抽样核对实时来源。`spec-003` 用完整响应验收实际保存及应用。

[官方近期 JSON](https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=8&mkt=zh-CN) · [2026 年 10 月档案](https://raw.githubusercontent.com/Zhu-junwei/bing-wallpaper-archive/master/2026/10/all.json) · [2026 年 11 月档案](https://raw.githubusercontent.com/Zhu-junwei/bing-wallpaper-archive/master/2026/11/all.json) · [档案采集脚本](https://github.com/Zhu-junwei/bing-wallpaper-archive/blob/master/update_bing.sh) · [独立交叉来源](https://github.com/npanuhin/Bing-Wallpaper-Archive)
