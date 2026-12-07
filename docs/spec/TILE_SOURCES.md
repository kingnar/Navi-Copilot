# 在线瓦片源准入表（M3）

> 准入门槛：URL、请求头、署名、配额、离线许可、是否允许 App 调用，逐项核实闭环才进内置目录；任一项没闭环只能放「需自备密钥」组并明示【待核实】。核对日期 2026-12-06；条款会变，发版前复核。

| 源 | 组 | URL / 请求头 | 署名 | 配额与离线 | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| OpenStreetMap 标准 | 内置 | `https://tile.openstreetmap.org/{z}/{x}/{y}.png`；须稳定可识别的 User-Agent（本 App：`NaviCopilot/<版本> (iOS; marine pilot aid)`，库默认 UA 会被封）；原生 App 无 Referer 可接受 | 「© OpenStreetMap contributors」常显，不得藏在开关后 | 遵守缓存头；无缓存头时至少保留 7 天；**禁止**批量预取、离线包、.mbtiles；无 SLA，可随时封禁 | 已核实（来源：OSMF 瓦片政策页） |
| NOAA 电子海图（美国） | 内置 | `…/MCS/ENCOnline/MapServer/exts/MaritimeChartService/MapServer/export?bbox={bbox}&bboxSR=3857&imageSR=3857&size=256,256&format=png32&transparent=true&f=image`（2026-12-06 实测返回切萨皮克湾海图）；根服务 `MCS/NOAAChartDisplay` 不含 ENC，不可用 | NOAA Office of Coast Survey | 动态导出、非预切片（`exportTilesAllowed=false`）；每周五下午更新可能短暂停服；条款与「不得用于航行」声明未取得原文 | **已核对（2026-12-07）**：海图为公有领域（Coast Survey FAQ；data.gov 标 CC0），请求但不强制署名；ENC Online 服务页声明「不适用于航行、不满足 33/46 CFR 载图要求」——本 App 免责声明已覆盖。未找到该 MapServer 单独的 API 使用条款页【如需商用再向 NOAA 确认】。动态导出非预切片，不做离线 |
| 天地图影像 / 注记 | 需自备密钥 | `t0–t7.tianditu.gov.cn` WMTS，`TILEMATRIXSET=w`，`tk={key}`（形式来自公开接口说明，未实测） | 「天地图」 | 2026-12-07 联网检索未找到官方条款原文（仅有 2022 年第三方转述，称版权要求只剩署名）；tk 类型、Referer 校验、缓存与离线条款仍**无依据**。继续留在「需自备密钥」组，不做离线；需用户到官网核对后再放开。**2026-12-07 补：官网对自动化访问返回 HTTP 418（WAF 拦截），未绕过；用户在浏览器打开「服务条款」页并粘贴原文。** 该页只有 5 条通则（守法、禁技术破坏、禁商业宣传与广告、数据不担保时效、服务注册审查）和「国家基础地理信息中心保留解释权」，**完全没有**提到：手机 App 能否使用、tk 应用类型、缓存 / 离线存储、审图号、署名格式。因此这些问题**仍无依据**，结论不变；另需注意第一条「不得利用天地图散布广告以及其它商业化的宣传」，本 App 不得做成商业宣传用途。待用户在官网开发者文档 / 密钥申请页（非本条款页）继续核对，或用 App 内测试按钮实测 403 | 〔2026-12-07 用户确认：天地图官网只有服务条款，没有开发者文档或使用协议，故 App 内调用、缓存、离线、审图号均无书面依据，保持「仅需自备 tk、不做离线包、termsVerified=false」。〕
| OpenFreeMap 矢量样式 | 未入目录 | 样式 `https://tiles.openfreemap.org/styles/{liberty,bright,positron}`；免密钥；离线下载每次 ≤3000 瓦片 / 50 MB、≤4 并发、须唯一 UA | MapLibre 自动加；他处需「OpenFreeMap © OpenMapTiles Data from OpenStreetMap」 | 商用与移动 App 允许；ToS 无 SLA | 已核实（ToS 最后更新 2026-11-24，原文复核）：移动 App 可用同样样式；离线下载须每次 ≤3000 瓦片且 ≤50 MB、≤4 并发、唯一 UA、由用户逐次发起，更大另联系 info@openfreemap.org；ToS 禁止其他自动化采集；无 SLA、可随时停服；署名行见快速入门示例（非明文强制，本 App 常显）。**已作为「底图样式」落地**，离线包未做 |
| Open Waters Seamap | **已入内置底图样式（2026-12-07 用户决定）** | 矢量 `https://tiles.openwaters.io/seamap/tiles.json`、样式 `…/seamap/style.json`；无密钥 | 「© Open Waters: Seamap（CC BY 4.0）」+「© OpenStreetMap contributors」 | 瓦片 / 样式 CC BY 4.0；未写限速 / 配额。**官方明示「不得用于航行」**，深度未归算到基准面、不含潮位。来源：OSM wiki 与 GitHub openwatersio/seamap README | 作为 BaseStyle 提供，设置页常驻红色「不得用于航行」警告，署名栏同带该句 |
| Open Waters Seascape | **已入内置底图样式（2026-12-07 用户决定）** | 矢量 `…/seascape/vector.json`（contours / soundings / depare，z4–15）、栅格 DEM `…/seascape/raster.json`、样式 `…/seascape/style.json` | 「© Open Waters: Seascape（ODbL）」+「© OpenStreetMap contributors」 | 瓦片 ODbL；同样明示「不得用于航行」、水深未归算基准面、无潮位；未写限速 | 作为 BaseStyle 提供，常驻红色警告；不得用其判断水深 / 富余水深 | 〔Seamap 样式文件本身已内含 Seascape 的水深图层，App 里两个开关可同时打开；只开 Seamap 时隐藏这些图层，只开 Seascape 时直接用 Seascape 样式（底层为 OSM 栅格）。〕
| OpenSeaMap 海标叠加 | 未入目录 | 官方 FAQ 页 404，tile URL 与使用政策**未取得原文** | — | 仅有搜索摘要：数据 ODbL、图块 CC BY-SA 2.0（二手，未核）；OSM 标准瓦片政策不适用于 OpenSeaMap | 无依据，不入内置；用户决定自行以自定义源添加 |
| MapTiler | **已作为内置底图（需自备密钥，2026-12-07 用户要求 8 项可选可保存）** | `https://api.maptiler.com/maps/{id}/style.json?key=`；id：streets-v4 / ocean-v4 / satellite-v4 / hybrid-v4 / topo-v4 / base-v4（取自 MapTiler 官方 client-js 样式清单，旧 v2 已标弃用）；Vector = OpenFreeMap Liberty 图层 + `tiles/v3/tiles.json`；Custom = 用户填地图 ID 或 api.maptiler.com(.eu) 样式地址 | 「© MapTiler © OpenStreetMap contributors」 | 商业服务，条款**未核对【待核实】**；**未用真实密钥实测**（无密钥）；密钥只存 Keychain，Vector 样式文件含密钥，加载后立即删除；不做离线包 | 用户填密钥并「保存」后才请求 |

## 坐标系守卫
拒绝域名后缀：`amap.com autonavi.com gtimg.com map.qq.com baidu.com bdimg.com bdstatic.com`（GCJ-02 / BD-09 偏移）。公网 http 一律拒绝，仅私网 / 回环 / `.local` 允许明文。

## 投影
- 3395 当 3857 显示会整体偏南：31°N 处约 10.17 nm（独立计算，与竞品提示的 10–11 nm 吻合）。
- 3395 / ArcGIS 4326 需重投影，见 HANDOFF 的可行性验证结论。
