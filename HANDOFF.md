# HANDOFF（四栏快照）

## 1. 核心目标
净室自研 iOS 引航 / 辅助靠泊 App「领航助手」，产出无签名 IPA（用户自行重签）。完整方案：`docs/PLAN.md`；规格：`docs/spec/SPEC.md`。

## 2. 已锁定数据与约束
- 方案已获用户批准（2026-12-06），v1.0 范围全部保留；每里程碑有会话上限，超 1.5 倍停手报告并把 ◇ 项移 v1.1。
- 拟购设备 KSN11-WB / CP3-BW 大概率是纯插头 → v1 靠泊必须在「AIS 级」可用；带 ROT 终端是另一分支。
- iPad / iPhone 同等精修；部署目标已定稿 iOS 27.0。用户设备：iPhone 15 Pro Max、iPad Pro 11 寸一代（仅 WiFi，无蜂窝），均 iOS 27.0.1，企业证书自签（无 7 天过期）。M0 真机重签启动已通过。iPad 无蜂窝 → 船上按完全离线设计。
- 不解密 FairPlay / SENC / S-63；竞品笔记不入库（在 `~/Developer/_research/navi-copilot/`）。
- 工具链：Xcode 27.2、Swift 6.4.2、XcodeGen 2.49.0、MapLibre 7.1.0（exactVersion）；iOS 27.2 模拟器运行时已装（无需下载）。

- 设备事实（用户确认 2026-12-06）：KSN11-WB / CP3-BW 无 ROT、有 GNSS、WiFi+蓝牙。融合默认：位置/SOG/COG 取插头 GNSS（必须标定天线位置），艏向/ROT 取 VDO；终端级与零偏校核降为 v1.1。详见 docs/PLAN.md「设备事实更新」。

## 3. 当前完成进度
- M0 骨架：契约、两个 Swift 包（各 1 个单测）、XcodeGen 工程、MapLibre 空壳（本地 style.json）、`build_ipa.sh` / `check.sh` / `setup.sh`、SPEC 初稿含 FMEA、Runbook 技能。iPad 模拟器已验证能启动并渲染地图背景。
- 实测：SPM 的 MapLibre 动态框架在 `CODE_SIGNING_ALLOWED=NO` 下会自动嵌入 `Frameworks/`。

- M1 第 1 段完成（2026-12-06，解析层；M1 整体未完成）：`LineFramer`、NMEA 校验与拆分、GGA/RMC/VTG/HDT/ROT/THS 解码（无效态不填默认值）、AIS 6-bit 位读取、VDM/VDO 多片组包、报文 1/2/3/5/18/24/27 解码；gpsd 黄金样本 1/3/5/18/24/27 全部逐字段一致。

- M1 第 2 段完成：HeadingKalman([ψ,r]，含终端/AIS ROT 观测、跨 0° 回绕)、OwnShipFusion（逐量选源、按源类型新鲜度、无效不填充、HDT 默认不用、±127 快速转向）、DevicePresets（含私网/回环判定、子网推荐）、记录行格式与回放调度。纯逻辑，40 个单测全绿。

- M1 第 3 段完成：TCPSource（连接超时、静默看门狗、指数退避、私网强制 WiFi/回环豁免、本地网络权限识别）、UDPSource、AISEncoder + Scenario + EmitterServer + `navi-emitter`、回环端到端测试（48 个单测）。App「数据源」页：预设、连接/演示船/断开、融合读数（来源+时龄+过期标记）、原始语句监视、记录到 Application Support。iPad 13 寸模拟器演示船验收通过（GNSS 位置/速度、VDO 艏向与 ROT±σ 均显示，62 句有效 0 错误）。

- M1 收尾完成（v0.2.0）：App 回放（记录文件→融合，iPad 模拟器 40/86 行回放验证）、UDP 入口、断开后读数时龄继续增长标过期（修复冻结假新鲜）、iPhone 模拟器布局验收。控制台只有系统噪声，无应用错误。49 个单测。

- M2 进行中（未发版）：纯逻辑已完成并提交——本地 ENU、船体多边形最小距离、CPA/TCPA 分级、AIS 目标库（合并静态、剔除本船、过期）、靠泊模式系泊抑制（只降级不隐藏）、解析圆弧预测（`Prediction`），共 67 个单测。App 已接入：`MapController`（本船 hull/艏向线/COG 线/预测弧 + AIS 三角图标 + 危险/注意矢量，靠泊模式 10 Hz、其余本船 2 Hz、AIS 2 Hz）、AIS 目标页（按风险排序、CPA/TCPA）、昼/暮/夜主题（夜间全红）、单位设置、`navi-emitter` 与 App 内「演示 +200 船」。iPad 13 寸 / iPhone 17 模拟器验收：200 目标下 55–60 fps、夜间无蓝色控件。

- M3 重投影已落地并实测（2026-12-07）：`MLNNetworkConfiguration.sharedManager.sessionConfiguration` 注册自定义 `URLProtocol`（`TileInterceptor`，主机 `reproj.navi.invalid`）可拦截 MapLibre 7.1.0 的瓦片请求（模拟器 37 次命中验证）。3395 / ArcGIS 4326 源经 `NaviCore.Reproject`（双线性重采样、可分离坐标轴、源瓦片集合）取同级源瓦片 → 合成 3857 PNG；3395 用 OSM 瓦片冒充验证链路无缝。单测含：45°N 偏移 49.43 px（对照 EPSG 公开参考值）、赤道恒等、取瓦片索引、4326 象限与缺瓦片透明。**假设待实测**：3395 与 3857 同瓦片网格范围；4326 为 2^(z+1)×2^z、左上 (−180,90)（ArcGIS 其他 LOD / 原点需读 `?f=json`，属 ◇ ArcGIS 自动配置）。DEBUG 构建支持启动参数 `-tileLayersJSON '<JSON>'` 注入图层（验收用，不入 Release 行为）。

- M3 MBTiles 导入完成（2026-12-07）：`NaviCore.MBTiles`（只读栅格、参数化查询、XYZ→TMS 行号、拒绝缺表与 pbf）+ App `MBTilesLibrary`（文件复制进 Application Support/MBTiles，URL 为 `mbtiles://<文件名>`）+ 拦截层直接读库回传。图层页「导入 MBTiles 文件…」用系统文件选择器。模拟器用自制 3 级演示库验证渲染；**真实第三方 MBTiles 与文件选择器流程未实测**（选择器需手点）。

- M3 矢量样式切换完成（2026-12-07）：设置页「底图样式」可选离线 / OpenFreeMap Liberty·Bright·Positron（`BaseStyle`）；切换时重载样式并在 `didFinishLoading` 重装本船 / AIS 图层与栅格叠加层（锚点 = 底图最上层）；署名常显；加载失败自动退回离线并提示。模拟器验证 Liberty 渲染。**未验证 / 已知限制**：切换后本船与 AIS 图层仅靠同一重装路径，未在带目标场景下截图确认；在线样式下夜间红光模式不覆盖底图（设置页已提示，夜航用离线底图）；Bright / Positron 未逐个截图；OpenFreeMap 条款（署名已加，离线限额 3000 瓦片）仍待写入准入表。

- M3 收尾（2026-12-07，用户授权全自动）：(1) 条款核对：NOAA 海图公有领域、服务声明不适用于航行 → 目录标已核对；OpenFreeMap ToS 原文复核（离线 ≤3000 瓦片 / 50 MB / ≤4 并发 / 唯一 UA / 用户逐次发起）；天地图联网检索无官方条款，仍待用户到官网核对，保持「需自备密钥」且不做离线。(2) ArcGIS 自动配置：`ArcGISService.parse`（3857/102100/3395/4326 标准全球方案，非标准原点 / 跳级 LOD / 动态服务明确拒绝），自定义源表单有「读取切片方案」，**未对真实 ArcGIS 服务实测**。(3) WMS：`WMSBuilder` 生成 EPSG:3857 GetMap 模板（1.3.0 用 CRS，1.1.1 用 SRS），表单有 WMS 折叠区，**未对真实 WMS 服务实测**。(4) 缓存：设置页环境缓存上限（0/50/200/500 MB）与清除。**未做：OpenFreeMap 港区离线包**——MapLibre 公共 API 无法限制并发，ToS 要求 ≤4 并发，无法保证合规；若要做须自写限速下载器（矢量瓦片入库 + 经拦截层供给），建议归 v1.1。

- M4 靠泊完成（2026-12-07，未发版）：核心（BerthLine 固定水域侧 / 6 关键点有符号距离与接近速度 / 夹角 / σ / 分级告警 / 60 s 轮廓预测，98 单测）+ App 层（BerthStore `berths.json` 含 schemaVersion、泊位页：手绘/坐标/翻转/重命名/GPX 导出、BerthGaugeView 10 Hz 仪表、海图关键点与预测轮廓）。iPad 模拟器截图：接近中（黄/绿分级）、越线（红 + 越线横幅）、AIS 级「未经实测标定」芯片均已见；未单独截「超速·红」与 iPhone 版。**M4 余项已补（2026-12-07）**：设置页「本船」四向尺寸（UserDefaults，仍默认演示值，上船前须改）、END 线（取最近端线，显示最近关键点→端线距离与速度）、危险级声音（`BerthAlarm`，.playback 会话、每 1.5 s 一声、仪表「确认」静音、降级后复位；模拟器仅验证了确认按钮状态，**未听到实际声音 / 未测静音键与中断**）。iPad 截图已见红色超速。
**未验证 / 限制**：真机与真实 ROT 数据；告警阈值 limit(d)=clamp(0.10+0.004·d,0.10,0.50) m/s 为未标定默认值（M1.5 后校准）；END 线仅评估最近一条且不参与泊位线选择。

- M5 引航终端完成（2026-12-07，未发版）：纯逻辑 `Terminal/`——SourceHealth（语句数据率 / 时龄 / 校验和激增告警 ≥10 条且 ≥5%/5 min）、ProprietaryRegistry（仅厂商归属提示）、RotBiasCheck（稳向窗口 120 s、转首 ≤10°、样本 ≥8、95% CI ≤0.5°/min 四项全满足才收敛，容差 1°/min）、OwnVesselFinder（0.25 nm、航向差 ≤30°、排除 31/32/36/37/50/52）；GST 解码、GGA 质量文字；`OwnShipFusion.crossCheck`（GNSS↔VDO 位置 >100 m、陀螺↔VDO 艏向 >5°，两源都新鲜才报）；陀螺艏向现在总被记录（供比对），仍默认不入融合。App：数据源页「终端健康」（语句表、校验和、专有语句、源间告警、ROT 零偏状态、本船候选确认）；终端 ROT + 零偏收敛且在容差内才升「终端级」。122 个单测（含新增 17）。iPad 模拟器验证面板显示正常。
**未验证 / 限制**：无专有语句字段解码（缺厂商说明书 / 实录，只有归属提示）；零偏校核与交叉校验未用真实终端数据验证，阈值为未标定默认值；演示船不发 HDT / 终端 ROT / VDO 艏向以外，故模拟器未走到「收敛」「候选本船」界面（仅单测覆盖）；◇ 安装位置标定未做（按计划可裁剪，归 v1.1）；航向偏置设置未做（仅在 >30° 时提示）。

- M6 航线潮汐完成（2026-12-07，未发版）：NaviCore `Route/`（GPX rte/trk + RTZ(XML) 导入：5 MB / 5000 点 / 坐标范围 / 拒 DOCTYPE / ZIP 暂不支持；大圆 XTE·DTG·ETA·航段自动前进；XTEAlarm：SOG≥1 kn、两侧、2 min 重复）、`Tide/`（37 港调和合成，与 weather-briefing 原引擎同站同刻 20 个黄金值逐一相等；站位缺 lat/lon 时解析 coordinate；UKC 代数扣减：水深+潮高−吃水−下沉量(Barrass)−波浪−RMSE，基准未核对只显示潮高）。App：「航线」页（航线库 routes.json、导入、激活、XTE 限、潮汐曲线+高低潮、UKC 表单）、海图航线虚线+航路点、激活航线读数面板、XTE 告警复用告警声音。136 个单测。iPad 模拟器验证：航线绘制、XTE 0.03 nm 左、潮汐页。
**未验证 / 限制**：◇ Wheel-over 线未做（归 v1.1）；ZIP 封装 RTZ 待 M7 的 ZIP 读取器；RTZ 的恒向线 / 大圆区分未做（统一大圆）；文件选择器导入流程与真实 GPX/RTZ 文件未实测；潮汐高低潮时间约 ±数分钟、预报不含气象；UKC 的海图水深基准须用户确认；XTE 告警声音未在真机听测。

- M7 S-57 完成（2026-12-07，未发版）：S57Kit——ISO 8211 解析（B(n) 位数、UCS-2 偶数偏移终止符、DR 前导空格容错、记录/字段数上限，3000 轮 fuzz）、GDAL CSV 码表（Bundle.module，缺失显式报错）、数据集装配（DSPM 拒绝清单 HDAT≠2/COUN≠1/DUNI≠1/DSTR≠2；SG2D/SG3D、COMF/SOMF；VRPT/FSPT 全字段；边=起止节点+中间点；环按节点 RCID 拼接、ORNT=2 反转、USAG 外/内环、RFC 7946 绕向；边界线剔除 MASK=1/USAG=3）→ GeoJSON（水深点拆单点带 depth/label，SCAMIN 分桶 zb）。三份 NOAA 样例（US5MA22M / US5MA1AM / US5CA13M）：要素数 = DSSI 声明的 NOGR+NOMR+NOCR+NOLR、无未闭合环、外环逆时针内环顺时针。NaviCore `Zip/ZipReader`（EOCD→中央目录、stored/deflate、拒 ZIP64/加密、zip-slip、条目/大小上限、CRC、声明长度不符即拒，2000 轮 fuzz）；ZIP 封装的 RTZ/GPX 现可导入。App：`ChartStore`（Application Support/Charts：原始 .000 + GeoJSON 缓存 + index.json，缓存版本升级自动重建）、`ChartsView`（导入 .000/ZIP、启停、定位、删除、安全水深）、MapController S-57 图层（夹在底图与叠加栅格之间；DEPARE 三色按安全水深、LNDARE、DEPCNT 与安全等深线加粗、COALNE、SOUNDG 文字、OBSTRN/WRECKS/UWTROC 危险圈；SCAMIN 分桶 minzoom；安全水深/主题只改样式阈值）、「超比例尺」与「未更新」常驻提示。字形：NotoSans-Regular 0-255.pbf（SHA256 已记 THIRD_PARTY_NOTICES）→ 离线底图也有文字。S57Kit 11 测试、NaviCore 142 测试、check.sh 全绿；iPad 模拟器验证渲染、水深标注、超比例尺芯片。
**未验证 / 限制**：`.001+` 更新文件不应用，仅在 ZIP 内检出时标「未更新」（单个 .000 无法知道旁边是否有更新）；多图幅仅按用途等级叠层（高用途在上），未用 M_COVR 裁剪重叠；DSTR 只接受 2 且未对照 S-57 原文再核；iPhone 版 / 夜间主题 / 多图幅叠层未截图；文件选择器导入流程未实测（模拟器是直接播种容器）；◇ 物标点选、◇ SLCONS/BERTHS→泊位线未做（归 v1.1）；无灯标/浮标/航标符号（只有危险圈）；UKC 目前由用户手输水深，不读图幅水深（所以「未更新图幅禁算 UKC」尚无调用点，若日后接入必须检查 `hasUnappliedUpdates`）。

- M8 发布（进行中，2026-12-07，未发版）：新增「关于 / 免责声明」页（精度与适用边界、许可、隐私）；前后台生命周期（beginBackgroundTask 宽限 → 断线 → 回前台重连，连接期间常亮屏）；靠泊页低音量横幅；SPEC §6 FMEA 验收记录（9 项里 ✅6 🟡3；#6 已补，见下）。iPhone 17 模拟器验收海图页与关于页。
**FMEA #6 已补（v0.8.0 之后）**：每源固定延迟 + VDO 秒戳时龄 + 乱序保护，设置页可填延迟，NaviCore 145 测试。**已知缺口**：#7/#8/#9 需真机；版本号仍是 0.3.0（出包时再改 project.yml）；iPad Pro 11 寸 fps 与 M1.5 实录标定仍待用户。

- S-57 与 GDAL 对照完成（2026-12-07，GDAL 3.13.3 经 Homebrew 安装，ogr2ogr 仅用于验证、不进安装包）：三份 NOAA 样例按对象类的要素数与 ogr 逐类相同；DEPARE / LNDARE 按 RCID 比面积与顶点数、DEPCNT / COALNE 比线长与顶点数，全部相对差 0；SOUNDG 点坐标与水深多重集完全一致（6 / 1177 / 3038 点）。**限制**：只对照了这 5 个对象类，其余类仅比了要素数；比对脚本在 scratchpad，未入库（样例文件本就不入库）。M7 退出标准中的可选 ogr2ogr 对照项关闭。

- 真机验证（2026-12-07）：用户主力设备为 iPhone 15 Pro Max（iOS 27.0.1，满足部署目标 27.0），故 iPad Pro 11" 帧率项改为 iPhone 帧率。FMEA #7 已实测：后台 10 s、25 s 不断线，超过 25 s 回前台数据先空再快速自动恢复；v0.8.1 缺口「断线 / 重连无提示」已在 v0.8.2 补横幅（模拟器已验证，真机待复测）；另观察到模拟器首次点连接停在「连接中」约十余秒，再点一次即连上，原因未查。待测：静音键 / 低音量横幅、帧率（10 Hz + 200 AIS）、本地网络权限弹窗、单客户端占用（emitter 不支持，需实物）。

- v0.8.3（2026-12-07）：加「试听告警声」；修坐标输入全角逗号被拒；靠泊时收起免责卡（0.8.2 在 iPhone 17 上面板过高，读数顶到状态栏下）。**用户反馈「船碰到泊位线没报警也没声音」未能复现**：模拟器里越线时显示「越线！」红条、红色「危险！点此确认静音」按钮、告警路径调用发声（`pointAlert`：d<0 或接近速度>限速即危险；限速 = 0.10 + 0.004·d m/s，上限 0.5）；音频本身模拟器听不到，试听按钮在模拟器返回「已发声」。**用户已在 iPhone 15 Pro Max 用 0.8.3 复测（2026-12-07，emitter 4 倍速）：试听与碰线报警（红条、危险按钮、声音）一切正常。** 此前未响多半是 1× 速度接近太慢（>12.5 m 只到「注意」级）或未进靠泊模式，未发现代码缺陷；静音键拨到静音下的行为用户只回「一切正常」，未单独记录。另：emitter 以 1× 速度只有 0.15 m/s 接近，距线 >12.5 m 只到「注意」级，不会响。

- 帧率真机实测（2026-12-07，iPhone 15 Pro Max，v0.8.3，「演示 +200 船」+ 靠泊模式 10 Hz）：用户报告 fps 读数一直保持 60，达标（≥30）。**限制**：用户只回「一直保持 60」，未分别记录缩放 / 拖动 / 发热后的数字与测试时长；该读数是 MapLibre 渲染帧率，不含 SwiftUI 仪表卡顿。iPad 帧率不再作为目标（用户主力设备为 iPhone）。

## 4. 下一步待办指令
0. M3–M7 均已完成（见上）；glyphs 已随 M7 补上。余：天地图条款（需用户核对）、OFM 离线包（v1.1）。下一步：M8 发布（双端布局打磨、性能、免责声明/关于、FMEA 逐项验收，上限 3）；IPA（v0.8.0 / v1.0.0）出包与打 tag 需用户确认。可选先装 GDAL 做 ogr2ogr 几何对照（须先问用户）。
1. M2 余项：(a) glyphs 字形（目前海图无文字标注；下载须记入 THIRD_PARTY_NOTICES 含 SHA256；Natural Earth 底图已完成：全球 50m + 中国周边 10m，`scripts/prep_basemap.py` 可重生成，模拟器长江口验证）；(b) 在 iPad Pro 11 寸一代**真机**上测帧率（模拟器 60 fps 不代表该机），达标后才算 M2 退出；(c) 本船尺寸目前是演示默认值，待 M4「本船」设置页；(d) v0.3.0 IPA 已出（build/NaviCopilot-0.3.0.ipa，未打 tag），iPad 真机帧率验证推迟（用户 2026-12-07 手边只有 iPhone，已授权继续推进）：待用户拿到 iPad 后重签、用「演示 +200 船」读左上角 fps；M2 退出标准的这一项仍未关闭，别当作已达标。
2. M1.5：设备到手后录 2–3 段真实靠泊数据，重标定新鲜度/滤波/精度等级与系泊抑制阈值。
3. 补黄金样本覆盖报文 2/4/19/21 与 NMEA 标准语句第三方样本；VDO 秒戳估时龄（P07）尚未实现。

- v0.8.4（2026-12-07，未打 tag）：按用户决定把 CaptMate 前 5 项在线海图纳入内置——Open Waters Seamap / Seascape 作为矢量底图样式（模拟器验证可渲染，带「不得用于航行」警告），MapTiler 卫星入目录需自备密钥；NOAA 与 OpenFreeMap 早已内置。OpenSeaMap / OSM / Esri 由用户自行添加自定义源。
- v0.8.6（2026-12-07，未打 tag）：底图选择抽成 BaseStylePicker（设置页与海图图层页共用）；Open Waters 两开关可同时开（Seamap 样式内含 Seascape 图层，按 id 切显隐）；MapTiler 8 项 + Keychain 密钥 + 保存。**MapTiler 未用真实密钥实测**，真机填密钥后需逐项看一遍（尤其 Vector、Custom 与 ocean-v4/topo-v4/base-v4 是否可用）。
- v0.9.1（2026-12-07，未打 tag）：风/气压可选模式（默认 ECMWF）；浪/海流接 Copernicus Marine 中转（oci-sg:/opt/ocean-relay，已部署，**待用户在服务器执行 copernicusmarine login 后才有数据**，未登录时 App 回退 Open-Meteo）。
- v0.9.2（2026-12-07，未打 tag）：Copernicus 中转已登录并实测通过（新加坡 / 长江口数值合理，20 点首次 ~19 s，缓存命中即时，内存峰值低）；补 scipy、改批量加载；App 超时 90 s。模拟器已确认 App 数据源「Copernicus Marine」显示绿色更新成功。
- v0.9.0（2026-12-07，未打 tag）：补齐 CaptMate 对照缺项——天气图层 / 沿线天气与 ETA（Open-Meteo）、航线反转 / 下一点 / 到达圈 / 到达告警 / 目标 ETA、本船轨迹、STW、ROT 声音；模式按钮换图标。未做：Copernicus 海流（需账号）、等压线（仅格点读数）、MET Norway 源。
- v0.8.12（2026-12-07，未打 tag）：显示模式 白天/夜晚/红光/自动（模拟器验证自动随系统深浅色、红光）。
- v0.8.11（2026-12-07，未打 tag）：图层页统一为左侧圆圈选择，去掉右侧开关；自定义源「作为底图」移入编辑表单（模拟器已验证）。
- v0.8.10（2026-12-07，未打 tag）：修自定义源「点一下就删除」，新增编辑表单与删除确认（模拟器已验证）。
- v0.8.9（2026-12-07，未打 tag）：① 底图互斥 / 叠加层自由叠加，设置页底图并入海图图层页；② 修 Open Waters 航标不显示（根因见 AGENTS.md §7：Native 过滤器不支持 zoom、sprite 数组只取第一张），样式在本机补丁后加载；③ 485 站改为「新加坡中转 → 官方直连（重试）→ 缓存」，中转地址在「取数线路」里可改。**未验证**：国内真机直连 / 中转实际耗时；Seascape 的水深数字在中国沿海本身稀疏（数据覆盖问题，非 bug）；自定义底图互斥只做了界面与逻辑，未用真实自定义源实测。
- v0.8.8（2026-12-07，未打 tag）：潮汐页再补三项：官方 485 站（NMDIS 网页接口 `publictide.nmdis.org.cn`，无书面条款、用户确认使用，未认证限 ±7 天，失败回退同名离线站/过期缓存）、手动纸质潮汐表余弦推演、曲线长按拖动读数。NaviCore 156 测试。**未验证**：拖动手势（模拟器无法触发，须真机）、手动表编辑交互细节；官方接口为非公开网页接口，可能变动。
- v0.8.7（2026-12-07，未打 tag）：潮汐页补齐 weather-briefing 的日期查询、农历潮汛（NaviCore `LunarTide`，3 个单测）、乘潮窗口。潮汛分级是源项目的经验表，未对照官方核验。
- 485 站官方潮汐数据条款核对（2026-12-07）：数据来自 `publictide.nmdis.org.cn`（国家海洋信息中心网页平台的内部 POST 接口，非公开 API）。其首页、潮汐页均无声明 / 条款 / 版权文字，常见声明路径 404，国家海洋信息中心官网首页也没找到版权声明入口；搜索未得到该平台条款。weather-briefing 的做法是带伪装 Referer 直连、未登录仅可看近 7 天（登录 30 天）。结论：**无书面授权依据，不移植进 App**；如要用，应先向国家海洋信息中心书面询问，或改用离线调和推算。

- M8 收尾（2026-12-07，未发版）：iPad 13 寸 / iPhone 17 模拟器复查主屏与数据源页布局无异常；SPEC FMEA 记录整理；THIRD_PARTY_NOTICES 补运行时在线数据源；`release.sh --version 1.0.0` dry-run 通过。**待用户决定**：是否 `--confirm` 发布 v1.0.0（用户此前说「先不发布」）；发布前真机仍欠：FMEA #7 复测横幅、#9 单客户端占用、MapTiler 真实密钥、M1.5 实录标定。CHANGELOG 的 [Unreleased] 内有多个重复「### Added」小节，归档时可合并（纯排版）。
- v0.9.3（2026-12-07，未打 tag）：天气并行取数 + 增量上图 + 移动不作废进行中请求 + 格点吸附 0.05°（用户真机 Open Waters 下风/气压不显示、浪/海流一直待获取；模拟器同配置可复现慢，服务端实测正常）。**真机待复测**，若仍不出需看天气页的红色错误文字（网络 / 中转）。
