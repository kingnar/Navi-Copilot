# 在线瓦片源准入表（M3）

> 准入门槛：URL、请求头、署名、配额、离线许可、是否允许 App 调用，逐项核实闭环才进内置目录；任一项没闭环只能放「需自备密钥」组并明示【待核实】。核对日期 2026-12-06；条款会变，发版前复核。

| 源 | 组 | URL / 请求头 | 署名 | 配额与离线 | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| OpenStreetMap 标准 | 内置 | `https://tile.openstreetmap.org/{z}/{x}/{y}.png`；须稳定可识别的 User-Agent（本 App：`NaviCopilot/<版本> (iOS; marine pilot aid)`，库默认 UA 会被封）；原生 App 无 Referer 可接受 | 「© OpenStreetMap contributors」常显，不得藏在开关后 | 遵守缓存头；无缓存头时至少保留 7 天；**禁止**批量预取、离线包、.mbtiles；无 SLA，可随时封禁 | 已核实（来源：OSMF 瓦片政策页） |
| NOAA 电子海图（美国） | 内置 | `…/MCS/ENCOnline/MapServer/exts/MaritimeChartService/MapServer/export?bbox={bbox}&bboxSR=3857&imageSR=3857&size=256,256&format=png32&transparent=true&f=image`（2026-12-06 实测返回切萨皮克湾海图）；根服务 `MCS/NOAAChartDisplay` 不含 ENC，不可用 | NOAA Office of Coast Survey | 动态导出、非预切片（`exportTilesAllowed=false`）；每周五下午更新可能短暂停服；条款与「不得用于航行」声明未取得原文 | **条款待核实**，暂不做离线 |
| 天地图影像 / 注记 | 需自备密钥 | `t0–t7.tianditu.gov.cn` WMTS，`TILEMATRIXSET=w`，`tk={key}`（形式来自公开接口说明，未实测） | 「天地图」 | tk 类型、Referer 校验、缓存与离线条款均未核实 | **待核实**，不做离线 |
| OpenFreeMap 矢量样式 | 未入目录 | 样式 `https://tiles.openfreemap.org/styles/{liberty,bright,positron}`；免密钥；离线下载每次 ≤3000 瓦片 / 50 MB、≤4 并发、须唯一 UA | MapLibre 自动加；他处需「OpenFreeMap © OpenMapTiles Data from OpenStreetMap」 | 商用与移动 App 允许；ToS 无 SLA | 已核实；待做「切换整套 style 后重装自有图层」再入目录 |
| Open Waters、OpenSeaMap、MapTiler | 未入目录 | — | — | — | 条款 / URL 未核实，不入内置；用户可作为自定义源添加 |

## 坐标系守卫
拒绝域名后缀：`amap.com autonavi.com gtimg.com map.qq.com baidu.com bdimg.com bdstatic.com`（GCJ-02 / BD-09 偏移）。公网 http 一律拒绝，仅私网 / 回环 / `.local` 允许明文。

## 投影
- 3395 当 3857 显示会整体偏南：31°N 处约 10.17 nm（独立计算，与竞品提示的 10–11 nm 吻合）。
- 3395 / ArcGIS 4326 需重投影，见 HANDOFF 的可行性验证结论。
