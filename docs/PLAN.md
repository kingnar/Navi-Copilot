# Navi-Copilot（领航助手）实施计划 —— 净室自研 iOS 引航 / 辅助靠泊 App

> 本文件 = 已批准方案（2026-12-06，含 Gemini 审核修订，修订处标「〔审 Pxx〕」）+ 审核处置记录。审核送审包与竞品分析笔记不入库，存放在 `~/Developer/_research/navi-copilot/`。

## Context
- **需求**：分析 CaptMate 2.3.104（Android）、CMNS COPILOT 4.0.8（iOS，广州胜泊航科）、SEAiq Pilot 5.8.2（iOS，Sakhalin），自研同类「航海导航 + 辅助靠泊」App，最终封装 .ipa。
- **现状**：`~/Developer/Navi-Copilot` 为空目录、非 git 仓库。
- **关键发现**：两款 IPA 主程序都是 FairPlay 加密（cryptid=1），Ghidra / Binary Ninja 只能看到密文；功能已通过帮助文档、符号表、未加密段与资源还原（三份只读分析已完成）。CaptMate 未加密，单开发者用 Canvas 自绘 S-57，证明「自研解析 + 自绘」可行。
- **产出**：按里程碑迭代，每个里程碑出一个可重签安装的无签名 IPA；v1.0.0 = 引航插头 / 国产引航终端（PPU）接入 + 态势与在线海图 + 靠泊仪表 + 航线潮汐 + S-57。
- **审核**：2026-12-06 经 Gemini 交叉审核（26 条），逐条处置见文末「Gemini 审核处置记录」；v1.0 范围经你确认全部保留，用会话上限与超期裁剪规则控风险。

## 已对齐决策（2026-12-06）
| 决策 | 结论 |
| :--- | :--- |
| 海图 | 自研 ISO 8211 / S-57 解析 + 简化 S-52 风格，MapLibre Native 渲染，叠 Natural Earth 离线底图；不做 S-63 |
| 在线海图 | 加入 CaptMate 式「内置在线海图目录」与「自定义瓦片服务器」，另加天地图（国内首选）与 NOAA 海图服务 |
| 数据源 | v1：船上 AIS 引航插头经 WiFi 透传（你拟购的 KSN11-WB / CP3-BW 据零售页均为 WiFi + 蓝牙插头，未见独立 ROT 与 GNSS，待厂家书面确认）+ 带 ROT / GNSS 的终端（若改购）+ 通用双天线 PPU 的标准语句。**v1 靠泊必须在纯插头（AIS 级）下可用**〔审 P02〕。BLE、手机 GPS、AD / Trelleborg 专有语句与 NTRIP 放 v2 |
| 签名 | 无签名 IPA（同 weather-briefing），你用爱思 / Sideloadly / 全能签自行重签 |
| 验收 | 下载 iOS 模拟器运行时；模拟器 + 本机场景发生器逐屏截图；M0 起加一次真机重签启动验收〔审 P14〕 |
| 设备 | iPad 与 iPhone 同等精修，两套布局（你锁定；审核建议改单端精修，已驳回）。部署目标定稿 iOS 27.0（用户设备：iPhone 15 Pro Max、iPad Pro 11 寸一代 WiFi 版，均 iOS 27.0.1，企业证书自签）（weather-briefing 为 16.0）〔审 P14〕 |
| 范围 | v1.0 全部保留，含 S-57 与 3395/4326 重投影（你 2026-12-06 拍板）；每个里程碑设会话上限与超期裁剪规则〔审 P13/P15/P16〕 |

## 设备事实更新（2026-12-06，用户确认）
- KSN11-WB 与 CP3-BW 都**不带 ROT 传感器**，支持 WiFi 与蓝牙，**带 GNSS**。（厂家书面确认仍未拿到，蓝牙是 BLE 还是经典蓝牙未知。）
- 结论：两台设备都走「纯插头」分支。艏向与 ROT 只能来自船上 AIS 的 VDO，靠泊精度上限是「AIS 级」，「终端级」与 ROT 零偏校核在 v1 无设备可用，降为有条件实现（有带 ROT 终端时再做，原 M5 中该部分标 ◇ 并默认移到 v1.1）。
- 设备自带 GNSS 带来的变化：位置、SOG、COG 可取插头 GNSS（预计 1 Hz，比 VDO 的约 10 s 新鲜得多），艏向和 ROT 仍取 VDO。插头 GNSS 天线不在船上固定位置，**必须做天线位置标定**（M5 的「安装位置辅助标定」从 ◇ 升为必做：用插头 GNSS 与 VDO 位置的长时间差值反推）。
- 蓝牙：用户确认 PPU 可经 WiFi 和蓝牙连 iPhone 与安卓。iOS 上能连说明蓝牙大概率是 BLE（或 MFi），但 GATT 服务/特征 UUID、是否为 MFi 仍【待核实】，需厂家文档或到手抓包。BLE 接入暂仍放 v2，是否提前由用户决定。
- 融合默认组合改为：位置/SOG/COG = 插头 GNSS（需天线标定），艏向/ROT = VDO；插头 GNSS 失效时回退 VDO 位置。

## 净室与合规边界
1. 不做 FairPlay 解密，不解密 CMNS 的 SENC（`SEFF1079`）/ `s52lookup.dat`，不碰 S-63，不复用 CaptMate 的 `tides.bin` / `world.bin`、不调用 captmate.com 的任何服务，不拷贝 OpenCPN 符号库（GPL），不复制任何代码、文案、图标、商标。
2. CaptMate 的功能信息已从 dex 字符串表还原；JADX 仅在核对个别交互细节时用，产物只放 scratchpad，不入库、不逐行移植。实现依据公开标准与自推公式：IEC 61162-1（NMEA 0183）、ITU-R M.1371-5、IHO S-57 Ed 3.1、IEC 61174 RTZ、GPX 1.1、OGC WMS/WMTS。
3. 设备默认 IP / 端口属事实性互操作数据，可做预设，标「据公开资料，待实测」。你自购设备的专有语句，按厂商文档或你设备的实录数据做互操作解析。
4. 内置在线源逐个核对服务条款：不允许 App 调用的移到「需自备授权」或删掉；署名按要求显示；只对允许离线的源开放离线包。
5. 新增 `THIRD_PARTY_NOTICES.md`，所有下载数据记录来源与 SHA256。
6. App 首屏与关于页声明：辅助参考工具，非型式认可设备，不替代 ECDIS 与正规瞭望，后台不监视。
7. 竞品分析笔记不进产品仓库，单独存放在 `~/Developer/_research/navi-copilot/`（不入 git、不外传）。产品仓库只放 SPEC：公开标准、自推公式、每个默认参数的取值理由〔审 P19〕。

## 范围（竞品对照）
| 功能 | SEAiq | CaptMate | CMNS | 本项目 |
| :--- | :---: | :---: | :---: | :--- |
| TCP/UDP 接入、设备预设、原始语句监视、记录 / 回放、演示船 | ✓ | ✓ | ✓ | v1 |
| 引航终端 / PPU：逐量选源、ROT 传感器融合、零偏校核、本船自动识别、安装位置标定、源间交叉校验 | ✓ | 部分 | ✓ | v1 |
| 本船按比例外形、艏向线、COG 矢量、带漂角与 ROT 的轮廓预测 | ✓ | ✓ | ✓ | v1 |
| AIS 列表、CPA/TCPA 分级与告警（靠泊模式抑制系泊目标） | ✓ | ✓ | ✓ | v1 |
| 内置在线海图目录 + 自定义瓦片服务器（占位符、投影重采样、ArcGIS、WMS、测试、缓存、MBTiles） | 部分 | ✓ | ? | v1 |
| 靠泊：泊位线（手绘 / 坐标 / 泊位库，SIDE + END）、首/尾/肩点距离与接近速度、夹角、纵向速度、告警 | ✓ | ✓ | ✓ | v1 |
| 航线 GPX/RTZ、XTE/DTG/ETA、Wheel-over 线、XTE 告警；潮汐 37 港、UKC | ✓ | ✓ | ✓ | v1 |
| S-57 显示、安全水深 / 等深线、物标点选、从 SLCONS/BERTHS 取泊位线 | ✓ | ✓ | 私有 | v1 |
| STS、支点 / 停船估算、距离日志、ROT 声音、BLE、手机 GPS、AD / Trelleborg 专有语句、NTRIP、S-57 更新文件、天气 | ✓ | ✓ | ✓ | v2 |
| S-63 / S-101 / S-102、账户订阅云服务 | ✓ | ✓ | ✓ | 不做 |

## 架构
```
Navi-Copilot/
├── AGENTS.md CLAUDE.md HANDOFF.md CHANGELOG.md README.md THIRD_PARTY_NOTICES.md
├── .agents/skills/navi-ios-build/SKILL.md     ← 构建 / 打包 / 模拟器验收 Runbook
├── scripts/ setup.sh check.sh build_ipa.sh fetch_data.sh
├── docs/spec/SPEC.md                          ← 净室规格、公式、参数理由、FMEA、验收用例
├── docs/testdata/                             ← 第三方黄金样本（注明来源与许可）、M1.5 实录（脱敏）
├── Packages/NaviCore/  NMEA AIS Devices Geo Quality OwnShip Berthing Collision Route Tide Replay Sim Zip
│                       + 可执行目标 navi-emitter（本机场景发生器，只用于演示与端到端，不作解码正确性判据〔审 P11〕）
├── Packages/S57Kit/    ISO8211 S57 Catalogue(GDAL CSV) Portrayal（输出 GeoJSON 要素 + 样式属性；CGPath 只用于生成符号图片；不 import UIKit〔审 P15〕）
├── App/  project.yml Info.plist Sources/{App,Features,Services,Map,Tiles,Theme} Resources/{style,glyphs,basemap,tile_catalog.json}
└── build/（gitignore）
```
- 语言模式〔审 P22〕：两个纯逻辑包用 Swift 6；App 壳用 Swift 5 模式并打开完整并发检查告警，减少 MapLibre ObjC 桥接噪音。单例用不可变 `Sendable` 或 `@MainActor`；锁用 `OSAllocatedUnfairLock`（iOS 17 无 `Mutex`）；`@preconcurrency import MapLibre`。
- 数据流：Source（TCP/UDP/回放/模拟）→ `LineFramer`（CR/LF 与 `$`/`!` 黏连拆分）→ 校验和 / tag block → 解码（标准语句 + 设备专有语句 + AIS 多片段）→ `SensorBus`（来源、单调时间、质量）→ `OwnShipFusion`（逐量选源）→ 靠泊 / CPA / 航线 / 预测 → `@Observable` 模型（UI 节流）；`Recorder` 旁路落盘（每行带单调时间与 UTC）。10 Hz 的本船与靠泊数据不经 SwiftUI 观察：`MapController` 和靠泊仪表各自按帧读取最新快照〔审 P22〕。
- 解析范围：NMEA GGA GLL RMC VTG GNS GST ZDA HDT HDG HDM THS ROT DPT DBT VBW VHW MWV RSA；AIS 1/2/3、4、5、9、14、18、19、21、24、27；设备专有语句插件化（`Devices/` 下按厂商注册解析器）。

## 核心算法（写入 SPEC.md，全部配单测）
```
船体系 x 向前、y 向右舷；r = ROT[°/min]·π/10800 rad/s（右转为正）
参考点 = 当前速度源的天线；关键点坐标 (x_P, y_P) 相对该天线；位置源不同时先按各自天线坐标换算〔审 P18〕
天线速度：u = SOG·cos(COG−HDG)，v = SOG·sin(COG−HDG)
关键点速度：u_P = u − r·y_P，v_P = v + r·x_P
船体系 → ENU：V_E = u_P·sinψ + v_P·cosψ，V_N = u_P·cosψ − v_P·sinψ（ψ = 真艏向）
缺有效 ROT 或 HDG：不推算首尾差，只显示天线处单一横移速度并标明（同 SEAiq 降级）〔审 P18〕
关键点 = 船首、船尾、4 个肩点（距首尾 15%，可改矩形角点）
泊位线建线时确定固定的「水域侧」单位法线 n̂_w（默认取建线时本船所在一侧，可手动翻转），之后不随 P 变化〔审 P03〕
有符号距离 d = (P − Q)·n̂_w（Q = 最近线段上的最近点；端点外取到端点的欧氏距离，符号仍按 n̂_w）
d < 0 表示关键点已越线：显示「越线」并红色告警，不翻转法线
接近速度 = −(V_P·n̂_w)，正值 = 靠拢；界面配「靠拢 / 离开」文字与箭头，不只靠正负号〔审 P24〕
夹角 = 艏向与最近线段的锐角 0–90°
预测：(u, v, r) 在船体系恒定，按解析圆弧求位置（|r| ≈ 0 时为直线），不做步进积分〔审 P18〕
  适用边界：该假设让对地速度随船艏一起转，没有分离水流；强横流下大角度转向会偏，界面标「不含流」
ROT 状态〔审 P09〕：0…±126 正常；±127 = 快速转向但无定量 → 停用预测并提示「快速转向」；−128 = 无 ROT
SOG < 0.15 kn 且 |ROT| < 2°/min 时隐藏预测
CPA/TCPA：相对运动线性外推（|ΔV|² ≈ 0 时取当前距离）；默认红 <0.5 nm 且 <20 min、琥珀 <1.0 nm 且 <30 min
近距离（默认 <0.2 nm）改用「当前时刻」两船多边形最小距离，v1 不做未来扫掠〔审 P12〕
  目标缺尺寸 → 按点加默认半径；缺艏向（511）→ SOG ≥ 1 kn 时用 COG，否则按圆
靠泊模式系泊抑制（只降告警等级，不隐藏目标）〔审 P12〕：NavStatus = 5，或连续 3 次报告 SOG < 0.3 kn 且距任一泊位线 < 50 m；
  拖带船（船型 31、32）、引航船（50）、拖轮（52）一律不抑制；以上阈值为默认值，实录后校准
支点（v2）：x_pp = −v / r（相对参考天线）
```
- 单测必含：纯横移首尾等速；绕天线纯转首；泊位线反向绘制结果不变；关键点越线后 d < 0 且接近速度不反号；±127 停用预测；解析圆弧与 0.1 s 小步积分对照；对遇 / 交叉 / 平行 CPA；圆弧半径 = 速度 / r。
- 潮汐 / UKC〔审 P20〕：
  - 只移植 `weather-briefing/ios/Sources/Services/HarmonicTideEngine.swift` 的调和合成部分（纯 Foundation），任意时刻潮高直接取连续函数 `predictAstronomicalTideCm`；不移植 `TideStationService.swift` 的逐时线性插值与 `pinyinCache`，所需数据结构自建。
  - `Bundle.main` 改 `Bundle.module` 并声明资源，加载失败显式报错。
  - 覆盖范围只有 37 个中国港口；每站显示自身潮高基准面（当地基准面，如「在平均海面下 xxx cm」）。
  - UKC 只在海图水深基准（S-57 的 SDAT）与潮高基准一致、或已人工确认时才计算，否则只显示潮高；显示「估算 ±拟合 RMSE」并在富余里扣除（实测最大 20.14 cm）。
  - v1 去掉 `DynamicUKCMath` 的气象增减水（没有气压 / 风输入），保留 Squat 与手动输入的波浪裕度。

## 数据质量与滤波
- 滤波只保留一套基线〔审 P23〕：艏向用 [ψ, r] 两状态 Kalman（R≈(0.3°)²，Q 按偏航角加速度 0.01–0.03°/s² 起调），按观测的实际时间差做预测（VDO 不等间隔）；终端 ROT 语句作为 r 的直接观测并入。20 s 线性回归只在单测里当对照，不进产品。
- ROT_AIS 解码：0…±126 → ROT = sign·(ROT_AIS/4.733)²；±127、−128 的处理见「核心算法」。速度按 (vE, vN) 矢量融合；靠泊模式禁止用 COG 代替艏向。
- 磁航向〔审 P06〕：HDM 一律不进融合，只在监视页显示；HDG 只在磁差字段有效时换算为真航向，否则按 HDM 处理；v1 不内置 WMM（放 v2）。
- 时间与延迟〔审 P07〕：每个数据源可配固定延迟（默认 0）；VDO 用报文里的 UTC 秒戳估算时龄，时龄超过门槛不进靠泊计算；零偏校核只在稳态窗口做（见 PPU 节），避免跨源相位差污染。
- 新鲜度〔审 P01〕：按源类型分别设门槛（默认值，实录后校准）：
  - 高频 NMEA（HDT / ROT / GGA 等）= clamp(3 × 实测中位间隔, 1 s, 5 s)。
  - VDO = clamp(3 × 实测中位间隔, 10 s, 35 s)。Class A 在低速航行时约 10 s 报告一次，靠泊页不再要求 ≤2 s。
  - 靠泊页按「最慢的必需量」决定精度等级，超过门槛才灰显；全部来自 VDO 时显示「AIS 级」并附更新时龄。
  - 计时一律用 `ContinuousClock`。
- 精度分级〔审 P08〕：「AIS 级」= 艏向与 ROT 只来自 VDO，接近速度分辨率不细于 0.05 m/s；「终端级」= 终端 ROT 在线且零偏校核已通过；其余为「未校核」。每个关键点附 ±|x|·σ_r。等级阈值在 M1.5 实录后标定，标定前界面写明「未经实测标定」。
- 无效即无效：RMC 状态 V、GGA 质量 0、VTG/GNS 模式 N、AIS 不可用值（HDG 511、SOG 1023、COG 3600、纬度 91、经度 181）不进融合；剔除本船 MMSI 的 VDM；严禁用默认值或旧值填充。
- 每个位置源单独配置天线坐标，融合前换算到船体参考点；AIS 类型 5 回填的偏移只作建议值，可手动覆盖并显示来源。

## 网络接入
- TCP：`NWConnection`；目标是私网地址（10/8、172.16/12、192.168/16）时设 `requiredInterfaceType = .wifi`（避开蜂窝与 VPN 接管），回环 127.0.0.1（模拟器验收）不加此约束〔审 P05〕；自设连接超时（`.waiting` 不会自行失败）；5 s 无数据看门狗；指数退避重连；识别本地网络权限被拒并引导去设置；设备只允许一个客户端时明确提示。
- UDP：BSD socket + `DispatchSourceRead`（`SO_REUSEADDR/SO_REUSEPORT`）；v1 只承诺单播（组播授权需 Apple 审批，重签包拿不到）；界面显示本机 WiFi IP（`getifaddrs`）便于把设备设成单播；10 s 无包提示改用 TCP。
- 按当前 WiFi 子网推荐预设。预设（据公开资料，待实测）：KSNTEK KSN11-W 系 / PilotsTech AW2016 TCP 192.168.1.1:8888（旧 60000）；KSNTEK ROT 型（KSN11-C ROT / AW2016C-ROT）TCP 192.168.2.1:8888；CENKIN COE·COE+·CP3 / GlobPilot TCP 192.168.1.1:2000；CENKIN CP4/CP6 TCP 10.10.100.254:8899；Vesper XB-8000 TCP 192.168.15.1:39150；MiniPlex-2Wi TCP 10.0.0.1:10110；Digital Yacht iAIS UDP 2000；通用 UDP 10110。KSN11-WB、CP3-BW 的地址端口以到手实测为准。
- Info.plist：`NSLocalNetworkUsageDescription` 必需；不用 Bonjour 就不加 `NSBonjourServices`。
- ATS〔审 P21〕：不开 `NSAllowsArbitraryLoads`，改用 `NSAllowsLocalNetworking`，局域网里的明文瓦片服务可用。公网自定义瓦片 / WMS 源必须 HTTPS；填了公网 http 地址时拒绝并说明原因（这一点比 CaptMate 少支持）。直接用 IP 地址访问是否受 ATS 限制【待核实】。
- 蜂窝上网〔审 P04〕：引航插头的 WiFi 若下发网关，iPad 会停用蜂窝上网（OzRunways、ForeFlight 对同类 WiFi 设备有相同说明）。App 内给指引：蜂窝版 iPad 对插头 WiFi 改手动 IP、路由器留空【待实测】；WiFi 版 iPad 在船上按完全离线处理。

## 引航终端（PPU）接入与标定
- **按设备能力分两支**〔审 P02〕：
  - 纯插头（KSN11-WB / CP3-BW 大概率属此类）：只透传船上 AIS 引航插座的数据（VDO / VDM；是否另有 HDT / ROT 取决于船上 AIS 的接线【待核实】）。M5 收缩为设备预设、专有语句（若有）、健康面板、源间交叉校验、本船识别；靠泊精度为「AIS 级」。
  - 带 ROT / GNSS 的终端（如 SEAiq 文档列出的 KSN11-C ROT，零售页可见的 KSN11-B PRO GNSS；现售型号与规格以厂家确认为准）：再加 ROT 融合、零偏校核、安装位置标定，才可能达到「终端级」。
- **逐量选源**：位置、SOG/COG、艏向、ROT 各自可选来源（自动 / 指定源 / 本船 AIS / 计算值）。默认组合：位置、航速、航向、艏向取船舶 VDO；有终端 ROT 时 ROT 取终端；终端 HDT（陀螺积分、需初始化）默认不用，开启时须与 VDO 艏向持续比对。
- **专有语句**：先按标准语句工作；`$PKSNTEK`（KSNTEK）、`$PCOET/$PCOEP`（CENKIN，含义待核实）等，按厂商 NMEA 说明书或你设备的实录数据逐字段补齐，未识别的语句原样显示在监视页。
- **ROT 零偏校核**（仅带 ROT 终端）：稳向航行时，用 VDO 艏向的长窗回归与终端 ROT 比对，估计零偏并提示去设备页面重新标定（零偏 1°/min 在船首距天线 150 m 处会造成约 4.4 cm/s 横移速度误差，比噪声更要紧）。收敛条件〔审 P08〕必须写进 SPEC，至少四项：窗口时长、窗口内最大转首量、最少 VDO 样本数、零偏估计的置信区间宽度；四项都满足才判「通过」并挂「终端级」，否则保持「未校核」。具体阈值用 M1.5 实录校准；1° 量化在近乎恒定艏向下不是白噪声，这一点要在阈值里体现。
- **本船自动识别**：终端自带 AIS 接收、收不到 VDO 时，从 AIS 目标中找「0.25 nm 内、航向相近、非引航船 / 拖轮」的船，提示确认为本船，随后隐藏该目标并回填船名、尺寸与天线位置。
- **安装位置辅助标定**：终端自带 GNSS 时，用其位置与船舶 AIS 位置（含 A/B/C/D 偏移）的长时间差值反推终端在船上的位置，给出建议值并由人工确认。
- **源间交叉校验**：位置相差超过阈值（如 100 m）、艏向相差超过阈值、某源停更或校验和错误激增时告警。
- **通用双天线 PPU**：按标准语句支持高频 HDT/THS/ROT、GST 精度、GGA 的 RTK 质量标志与航向偏置设置；AD Navigation / Trelleborg 专有语句与 NTRIP 放 v2。
- **健康面板**：各源数据率、最近更新、语句统计、校验和错误；若专有语句含电量或状态则一并显示。

## 在线海图与自定义瓦片服务器
- **准入门槛**〔审 P17〕：M3 开工前逐源建表，锁定瓦片 URL、必需请求头（UA / Referer）、署名、配额、是否允许离线、是否允许 App 内调用。任一项没闭环的源不进内置目录，只能由你作为自定义源添加。
- **内置目录候选**（`tile_catalog.json` 描述）：
  - OpenFreeMap 矢量样式：免密钥，OSM 数据，按 ODbL 署名。离线下载按其快速入门的限额：单次不超过 3000 张瓦片或 50 MB、最多 4 个并发、带独有 UA，更大要联系运营方。
  - Open Waters Seamap / Seascape：条款待核实（审核称其源码为 GPL-3.0 并声明不得用于航行，未验证）。
  - OpenStreetMap 标准栅格：遵守 OSMF 瓦片政策，标 UA，不批量预取，不做离线包。
  - OpenSeaMap 海标叠加：条款待核实。
  - MapTiler：需你自备密钥。
  - 天地图：需你自备 `tk`，国内首选。只用 `TILEMATRIXSET=w`（Web 墨卡托）的切片，影像 `img` + 注记 `cia` 两层（矢量 `vec` + `cva` 同理），`t0–t7` 子域展开为 tiles 数组〔审 P17〕。`tk` 类型与移动端 Referer 校验【待核实】，测试按钮须能显示 403 的原因。条款核清之前不做离线包。
  - NOAA 海图显示服务：美国水域，公有领域。
- **自定义服务器**：
  - URL 占位符共 6 个，处理方式：
    - `{z}{x}{y}`：直连。
    - `{-y}`：转为 MapLibre `scheme: tms`。
    - `{s}`：展开为 tiles 数组。
    - `{q}`：转为 `{quadkey}`。
    - `{key}`：运行时从 Keychain 注入。
    - `{bbox}`：转为 `{bbox-epsg-3857}`。
  - 投影：Web Mercator 直连。EPSG:3395（椭球墨卡托）与 ArcGIS EPSG:4326 切片由 App 内重投影后再交给 MapLibre，用 Core Graphics 逐行重采样；3395 需要拼接纵向相邻的源瓦片。v1 保留（你已拍板），但 M3 第一步先做限时验证〔审 P16〕，两条路线只选一条落地：
    - 用 `MLNNetworkConfiguration` 注入自定义 `URLProtocol` 拦截保留主机名的请求，必须在创建第一个 `MLNMapView` 之前完成；
    - 或起本机 127.0.0.1 瓦片服务，必须处理退到后台后监听失效。
  - ArcGIS MapServer：粘贴服务地址后读 `?f=json` 的 tileInfo（wkid、LOD、原点）自动配置；无缓存切片的动态服务走 export + bbox。
  - WMS：1.3.0 用 EPSG:4326 时注意轴序（纬度在前）。
  - 测试按钮：取当前视野中心一块瓦片，显示 HTTP 状态、耗时、内容类型和预览。
  - 图层参数：minzoom/maxzoom（超出后放大显示）、透明度、请求头（UA/Referer）。
  - 图层顺序：叠加层 > S-57 > 底图。
- **船上底图策略**〔审 P04〕：泊位线在岸上联网时用影像画好，以坐标存入泊位库，不依赖影像；船上离线时使用泊位库 + OpenFreeMap 港区离线包（限额内）+ 导入的 MBTiles + Natural Earth + 平时浏览留下的环境缓存。MapLibre 环境缓存上限可设、可清除；离线包只对允许离线的源开放。
- **坐标系守卫**：不提供高德 / 腾讯 / 百度（GCJ-02 / BD-09）源，自定义源命中这些域名直接拒绝。另外提醒：影像有配准误差，手绘泊位线须用已知点或靠妥后的实测距离校核。
- **样式切换**：切换到在线矢量样式时，`MapController` 在每次 style 加载完成后重装本船、AIS、泊位、航线、S-57 等自有图层与图标。

## 海图与底图（S-57 / MapLibre）
- **S57Kit**
  - ISO 8211 严格按 DDR 格式控制解析；`B(n)` 的 n 为位数（NAME 5 字节、LNAM 8 字节）；二进制小端；DR 前导支持 'R'。
  - 词汇级看 DSSI 的 AALL/NALL：0 ASCII、1 Latin-1、2 UCS-2 小端；第 2 级终止符是偶数偏移上的 `1F 00` / `1E 00`（否则中文名在「丞」U+4E1E、「丟」U+4E1F 处被截断），用合成夹具单测。
  - SG2D/SG3D 先 YCOO 后 XCOO，÷COMF，水深 ÷SOMF；DRVAL1、DRVAL2、VALSOU 在 ATTF 里是文本值，不乘系数〔审 P10〕。
  - DSPM 不是 HDAT=2（WGS 84）、COUN=1（经纬度）、DUNI=1（米）的图幅拒绝导入；记录并显示 SDAT（测深基准）与 VDAT（垂直基准），UKC 计算前须与潮高基准核对〔审 P10/P20〕。DSSI 的 DSTR 只接受 2（链节点，ENC 产品规范要求；M7 开工时对照 S-57 原文再核一次）。
  - VRPT 有 NAME / ORNT / USAG / TOPI / MASK 五个子字段（ENC 中后几项常为 255），FSPT 有 NAME / ORNT / USAG / MASK 四个；一律按 DDR 读全字段，不硬编码〔审 P10，纠正首轮 K8 的转述错误〕。
  - 边 = 起始连接节点 + SG2D 中间点 + 终止连接节点（VRPT 的 TOPI 定起止）；面环按节点 RCID 首尾匹配拼接，ORNT=2 反转，FSPT 的 USAG 1/3 为外环、2 为内环，输出 RFC 7946 绕向；边界线单独生成，剔除 MASK=1 与 USAG=3 的边。
  - 多图幅按 INTU + M_COVR 覆盖面选图，导入时给被更高用途等级覆盖的低等级要素打标过滤。
  - 安全等深线取现有 VALDCO 中 ≥ 设定值的最小值；DRVAL1 缺失按浅侧处理；显示比例大于 CSCL 标「超比例尺」。检测到 `.001+` 更新文件（v1 不应用）时：该图幅常驻「未更新」横幅，显示 EDTN/UPDN/ISDT，并禁止用该图幅的水深算 UKC〔审 P10〕。
  - ISO 8211 / GPX / RTZ 一律当不可信输入：越界检查、分配上限、fuzz 单测。
- **MapLibre**
  - 内置本地 `style.json`（不传 styleURL 会去拉在线默认样式）；glyphs PBF 经 `asset://glyphs/{fontstack}/{range}.pbf` 引用，XcodeGen 中 glyphs 目录设 `type: folder`；中文优先用 `MLNIdeographicFontFamilyName` 系统字体本地渲染。
  - 独立 `MapController` 在主线程按图层节流写 `MLNShapeSource.shape`：本船 10 Hz（仅靠泊模式），AIS ≤2 Hz，静态层不动；不在 `updateUIView` 里重建图层；不用 annotation view。
  - AIS / 本船 / 危险物 symbol 层设 `iconAllowsOverlap` 与 `iconIgnoresPlacement`；大比例尺下有尺寸的船画成 fill 多边形；`preferredFramesPerSecond = 30`；艏向向上用滤波艏向加死区；昼 / 暮 / 夜只改 paint 属性，不重载 style。
  - S-57 只走一条渲染管线〔审 P15〕：S57Kit 输出 GeoJSON 要素 + S-52 风格属性（颜色类、线型、符号名），CGPath 只用于离线生成符号与图案图片。按图幅 × 主题拆 source；SCAMIN 按区间分桶，分到不同图层的 `minzoom`，不在 filter 里用 `zoom`（审核称 filter 中的 zoom 只按整数级求值【待核实】）。安全水深与安全等深线改动只改 style 表达式里的阈值，不重建缓存。缓存放 Application Support（Caches 会被系统清）。
- **Natural Earth**：全球 50m + 中国周边 10m 裁剪，取 `nvkelso/natural-earth-vector` 的 GeoJSON；source maxzoom 8–10，z≥11 隐藏（1:1000 万比例尺，岸线误差可达数百米至公里级）。

## App 与系统集成
- 布局：iPad 横屏海图与靠泊仪表左右分屏，竖屏上下分屏；iPhone 竖屏海图为主 + 底部读数抽屉 + 靠泊仪表全屏切换，横屏精简分屏。
- 页面：
  - 主屏：状态条显示 HDG/COG/SOG/ROT/POS 及其来源与新鲜度；支持北向 / 艏向向上 / 跟随；左上角显示图层切换。
  - 靠泊仪表：大数字、船-泊位示意图、分级变色与声音、精度等级。
  - 其他：AIS 列表与详情、数据源与终端（含健康面板）、本船、海图管理（在线目录 / 自定义服务器 / MBTiles / S-57）、航线、潮汐与 UKC、设置。
  - 靠泊页坐标显示到 0.001′。
- 前后台〔审 P09〕：进入 `.background` 时先用 `beginBackgroundTask` 保持连接一段宽限期（时长以系统实际给出为准【待实测】），宽限期内回到前台不断线、滤波不重置；宽限到期才断开连接、刷写记录、全部观测标过期；回到 `.active` 时重连并重设 `isIdleTimerDisabled`（仅连接数据源期间常亮）；`.inactive` 不断开。
- 告警声音：`AVAudioSession(.playback, .duckOthers)` + `AVAudioPlayer`（静音键下也响），处理中断；音量过低时常驻横幅；以视觉告警为主，支持确认与升级。
- 导入：
  - 自写最小 ZIP 读取器：以文件末尾的 EOCD → 中央目录为唯一目录来源（兼容带 Data Descriptor 的 ZIP）〔审 P25〕；用 Compression 框架的 raw deflate，只支持 stored/deflate，拒绝 ZIP64 与加密。
  - 防 zip-slip，限制条目数与解压总量。
  - security-scoped URL 先复制到 Application Support 再处理。
  - `.000/.gpx/.rtz/.nmea/.mbtiles` 声明 `UTImportedTypeDeclarations` 与文档类型。
  - 密钥（天地图 `tk`、MapTiler key、自定义 `{key}`）只存 Keychain，不进配置文件和日志。
- 长时运行：原始语句监视用环形缓冲；记录按大小轮转；按 `thermalState` 降帧。
- 数据文件〔审 P26〕：泊位库、航线、设置、记录元数据都带 `schemaVersion`；泊位库存 JSON，可导出为 GPX；读到更高版本时只读并提示。
- 记录文件〔审 P24〕：默认保留 30 天后自动清理（可设）；导出或分享前提示其中含船位、MMSI 等敏感信息。
- 可用性指标〔审 P24〕（写进 SPEC，默认值可调）：
  - 触控热区 ≥ 44 pt，靠泊页主要按钮 ≥ 60 pt，便于戴手套操作。
  - 夜间模式全红单色，自绘控件不用系统蓝色；系统控件（含 Liquid Glass）是否漏出蓝光，用模拟器截图检查【待核实】。
  - 日间用高对比配色；iPad 分屏与 Stage Manager 的最小窗口宽度下，靠泊页仍可用。
- 失效模式清单（FMEA）〔审 P09〕：M0 写进 SPEC。至少覆盖：数据过期仍显示、ROT 零偏、ROT ±127、泊位线配准偏差、磁航向混入、跨源时延、切到后台、告警被静音或音量过低、设备只允许单客户端且已被占用。每项写明检测方式和界面表现，并配单测或验收用例。
- 复用：`BridgeThemeMode`（`weather-briefing/ios/Sources/Theme/MaritimeDesignSystem.swift`，按 Swift 6 改造）；Bundle ID `com.kingnar.navicopilot`。

## 构建与打包
```
xcodegen generate --spec App/project.yml
xcodebuild -project App/NaviCopilot.xcodeproj -scheme NaviCopilot -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/DD -clonedSourcePackagesDirPath build/SPM \
  -archivePath build/NaviCopilot.xcarchive CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" archive
ditto build/NaviCopilot.xcarchive/Products/Applications/NaviCopilot.app build/ipa/Payload/NaviCopilot.app
(cd build/ipa && zip -qry -X ../NaviCopilot-$VER.ipa Payload)
```
- `project.yml` 仿 `weather-briefing/ios/project.yml`：`CODE_SIGNING_ALLOWED: NO`；packages 声明 MapLibre（`exactVersion` 执行时定）与两个本地 path 包；资源目录 `type: folder`；显式声明 schemes。
- `build_ipa.sh` 自检：
  - `Frameworks/MapLibre.framework` 存在。
  - `otool -L` 含 `@rpath/MapLibre.framework`，且 rpath 含 `@executable_path/Frameworks`。
  - 包内所有 Mach-O 用 `lipo` 查为 arm64。
  - 两个包的资源 bundle 都在。
  - 无 `*.debug.dylib`，无有效加密段。
  - 保留 dSYM，以便现场崩溃符号化；不需要 SwiftSupport。
- `check.sh`：两包 `swift test`（macOS）+ 每个包 `xcodebuild -destination 'generic/platform=iOS Simulator' build` + App 模拟器构建 + 契约钩子自检；提交前必跑。

## 里程碑（每个都要：单测全绿 → iPad 与 iPhone 模拟器截图验收 → 出 IPA → 更新 HANDOFF → 提交）
**风控**〔审 P13〕：范围经你 2026-12-06 确认，全部留在 v1.0。每个里程碑设会话上限，按一次满额会话计，是粗估，没有历史数据支撑。实际用量超过上限 1.5 倍就停下来报告，把该里程碑里标 ◇ 的项移到 v1.1，等你确认后继续。

| 里程碑 | 内容（◇ = 超期时可裁剪） | 退出标准 | 会话上限 | 产出 |
| :--- | :--- | :--- | :---: | :--- |
| M0 骨架 | `agent-init --tool claude-code --type generic`；下载依赖；XcodeGen 工程 + 两个包 + 脚本 + Runbook 技能；SPEC 初稿（公式、参数理由、FMEA）；竞品笔记放到仓库外；收集第三方黄金样本 | 带 MapLibre 的空壳在你的真机上重签后能启动〔审 P14〕；`check.sh` 全绿 | 2 | v0.1.0 空壳 IPA |
| M1 数据链路 | NMEA/AIS 解析、质量模型、逐量选源、磁航向规则、源延迟、TCP/UDP 源、预设与子网推荐、原始监视、记录 / 导出 / 回放、演示船；`navi-emitter` 按真实条件出数（VDO 约 10 s 间隔、1° 艏向、0.1 kn SOG、ROT_AIS 编码、终端 ROT 语句、噪声、零偏与延迟） | 第三方黄金样本全部解码正确〔审 P11〕；模拟器连 emitter 端到端显示正常；记录→回放逐行一致 | 4 | v0.2.0 |
| M1.5 真机冒烟（设备到手后上船） | 用 v0.2.0 录 2–3 段真实靠泊原始数据。不阻塞后续开发，但拿到数据后必须重标定滤波参数与精度等级阈值〔审 P08/P11〕 | 数据集脱敏入库，并纳入回放回归 | — | 数据集 |
| M2 态势主屏 | MapLibre + 本地 style + glyphs + Natural Earth、本船与预测、AIS 列表与 CPA 告警（含系泊抑制）、昼暮夜配色、单位 | 本船 10 Hz + 200 个 AIS 目标时，帧率日志 ≥ 30 fps；夜间截图无蓝光控件 | 3 | v0.3.0 |
| M3 在线海图 | 逐源条款表；内置目录；自定义服务器（占位符、测试按钮、◇ WMS）；3395/4326 重投影（先限时验证，再选一条路线落地）；◇ ArcGIS 自动配置；缓存、港区离线包、MBTiles、坐标系守卫 | 每个内置源的条款表闭环；重投影像素位置单测通过；测试按钮能显示 HTTP 状态和 403 原因 | 4 | v0.4.0 |
| M4 靠泊 | 泊位线（手绘 / 坐标 / 泊位库导入导出，SIDE + END，固定水域侧）、关键点有符号距离与速度及不确定度、夹角、纵向速度、轮廓预测、分级告警、靠泊仪表（10 Hz 不经 SwiftUI 观察） | 运动学单测全过（含越线、反向绘制、±127）；「接近中 / 超速 / 越线 / AIS 级」四种状态截图 | 4 | v0.5.0 |
| M5 引航终端 | 按设备能力分支：专有语句（据说明书或 M1.5 实录）、健康面板、源间交叉校验、◇ 本船自动识别；带 ROT 终端再加 ROT 融合、零偏校核、◇ 安装位置标定；通用双天线 PPU 标准语句 | 实录回放没有未处理语句（未知语句进监视页）；零偏校核收敛条件单测通过 | 3 | v0.6.0 |
| M6 航线潮汐 | GPX/RTZ 导入、激活航线 XTE/DTG/ETA、◇ Wheel-over 线、XTE 告警；37 港潮汐曲线、UKC（±RMSE、基准面核对） | XTE/ETA 单测通过；潮高与 weather-briefing 原引擎同站同刻一致 | 3 | v0.7.0 |
| M7 S-57 | S57Kit 解析、ZIP 导入与缓存、GeoJSON 单管线分层渲染、安全水深设置、◇ 物标点选、◇ 从 SLCONS/BERTHS 取泊位线 | NOAA 样例的记录数与几何闭合单测通过；若装了 GDAL，与 `ogr2ogr` 几何对照一致 | 6 | v0.8.0 |
| M8 发布 | 双端布局打磨、性能（10 Hz、内存、热）、免责声明 / 关于、FMEA 逐项验收、文档与 CHANGELOG | SPEC 验收清单全过 | 3 | v1.0.0 |

排序理由：
- 在线海图（天地图影像）是国内港口画泊位线的依据，所以排在靠泊之前。
- 终端专项依赖设备到手和实录数据，所以排在靠泊之后；标准 ROT 语句在 M1 就已接入，靠泊开发不受影响。
- S-57 风险最高，而国内官方 ENC 为 S-63 加密，在国内港口最晚才派上用场，所以放最后。

## 依赖与下载（批准本计划即视为同意以下下载；体积以执行时实测为准，偏差大会再问你）
| 项 | 来源 | 许可 | 约体积 | 用途 |
| :--- | :--- | :--- | :--- | :--- |
| iOS 27.2 模拟器运行时 | `xcodebuild -downloadPlatform iOS -architectureVariant arm64`（本机已确认支持该参数） | Apple | 约 8 GB 量级（待核实） | UI 验收 |
| XcodeGen 2.49.0 | `brew install xcodegen`（无依赖） | MIT | 约 10 MB | 生成工程 |
| MapLibre Native iOS | GitHub `maplibre/maplibre-gl-native-distribution`（SPM） | BSD-2 | 数十 MB（待核实） | 渲染 |
| 字形 PBF（Noto Sans 常规 / 粗体，拉丁区段） | GitHub `openmaptiles/fonts` | OFL | 数 MB | 地图文字 |
| Natural Earth 陆地 / 海岸线 GeoJSON | GitHub `nvkelso/natural-earth-vector` | 公有领域 | 5–15 MB | 离线底图 |
| S-57 对象 / 属性码表 CSV | GitHub `OSGeo/gdal` 的 data 目录 | MIT | <100 KB | S-57 解码 |
| NOAA ENC 样例图幅若干 | charts.noaa.gov | 美国政府公有领域 | 每幅 0.5–5 MB | 测试与演示 |
| GDAL（可选，M7 前单独问你） | Homebrew | MIT | 依赖多、体积大 | 用 `ogr2ogr` 当几何对照，不进安装包 |
| 第三方 NMEA / AIS 测试样本（候选：gpsd 测试数据、pyais 测试用例） | GitHub | 待核实（逐个记录许可） | <10 MB | 解码黄金样本〔审 P11〕 |

在线瓦片不预先下载：验收时模拟器会按需请求 OpenFreeMap、OSM、NOAA 等公开服务的少量瓦片，请求里只有瓦片坐标，不带任何个人信息。天地图、MapTiler 要等你在 App 里填入自己的密钥后才测。

## 验证
1. **单元测试**（`swift test`）：
   - NMEA：校验和与黏连拆分、各标准语句、专有语句插件。
   - AIS：6-bit 编解码往返、多片段、各消息字段与不可用值。
   - 黄金样本〔审 P11〕：第三方公开 NMEA / AIS 样本逐条比对期望字段，不依赖自写编码器；emitter 往返测试只算补充。
   - 几何与运动学：ENU 换算、上述靠泊运动学用例、CPA。
   - 滤波：只有 1° 量化艏向时，Kalman 的 ROT 误差落在推算范围内；加入终端 ROT 后误差下降；人为注入零偏后能被检出。
   - 瓦片：URL 模板展开、3395/4326 重投影的像素位置。
   - S-57：样例图幅的记录数、几何闭合、物标计数、UCS-2 夹具。
   - 安全与一致性：ZIP 恶意样本；潮汐与 weather-briefing 原引擎同站同刻输出一致。
2. **模拟器端到端**：
   - 本机起场景发生器：`swift run --package-path Packages/NaviCore navi-emitter --scenario berthing --device ksntek-rot --port 8888`。
   - 模拟器内的 App 连 127.0.0.1:8888（回环地址不受 `.wifi` 接口约束）。
   - 用模拟器 MCP 在 iPad 与 iPhone 上截图：主屏、在线底图与自定义瓦片测试、靠泊仪表（接近中 / 超速告警 / 精度等级）、终端健康面板、AIS 列表、潮汐、S-57 样例、夜间配色。
   - 同时读控制台，确认无报错。
3. **IPA 自检**：见「构建与打包」。M0 起每个里程碑的 IPA 都由你重签装机，先确认能启动〔审 P14〕；上船用实物终端按 SPEC 验收清单实测（模拟器测不到本地网络权限弹窗、广播与真实时序）。

## 风险与限制
- **靠泊精度取决于 ROT 来源**：
  - 只有 VDO 时，艏向 1° 量化，船首距天线 150 m。按 1 Hz 白噪声理想假设，20 s 回归后横移速度误差约 3 cm/s；按真实 VDO 间隔复算（20 s 窗、白噪声假设不变）：3⅓ s 一次约 4.3 cm/s，10 s 一次约 5.3 cm/s。低速缓转时量化误差不是白噪声，实际还会更差〔审 P08〕。常见靠泊速度只有 5–15 cm/s。
  - 有终端陀螺 ROT 时，噪声项大幅下降，主要风险变成零偏：1°/min 零偏约产生 4.4 cm/s 误差，所以零偏校核与「精度等级」显示是硬要求。
- **拟购设备可能不带 ROT**〔审 P02〕：零售页把 KSN11-WB 写作「WiFi & Bluetooth AIS Pilot Plug」，带 GNSS 的是另一款 KSN11-B PRO；CP3-BW 写作蓝牙 / WiFi 适配器。按纯插头买，靠泊只能到「AIS 级」（VDO 约 10 s 一次、艏向 1° 量化）。厂商官网被机器人验证挡住，最终以厂家书面答复为准。
- **国内港口缺海图**：官方 ENC 为 S-63 加密，国内港口主要靠「岸上用天地图影像画泊位线 + 泊位库 + 船上离线底图」。境外在线源（OpenFreeMap、OSM、MapTiler）在国内可能访问慢或不稳定。
- **船上上网**：连上插头 WiFi 后，蜂窝版 iPad 可能失去蜂窝上网，WiFi 版 iPad 完全离线；所以船上不能依赖任何在线底图〔审 P04〕。
- **网络限制**：重签包大概率收不到 UDP 广播；公网自定义瓦片源必须 HTTPS。
- **其他**：免费 Apple ID 重签 7 天过期，且可同时安装的自签 App 数量有限；简化 S-52 渲染不是认证 ECDIS 显示。
- **工程量**：M0–M8 需多会话推进，按契约用 HANDOFF 接力，子功能完结 `/learn` → `/compact`。M0 完成后，S57Kit 可在独立 worktree 并行开发（届时再提议）。

## 选购核对清单（下单前请厂家书面确认）〔审 P02〕
1. 是否内置独立 ROT 传感器、独立 GNSS。没有的话，靠泊只能到「AIS 级」；要「终端级」就问带 ROT 的型号（SEAiq 文档列有 KSN11-C ROT / AW2016C-ROT，现售情况待确认）。若有 ROT，再问零偏标定方法与稳定性、HDT 如何初始化。
2. WiFi：默认 IP / 端口、TCP 还是 UDP；同时允许几个客户端；是否下发网关（影响 iPad 的蜂窝上网）。
3. 蓝牙是 BLE 还是经典蓝牙（iPad 只能用 BLE，经典蓝牙对本 App 没用）。
4. 输出语句清单：除了船上 VDO/VDM 透传，有没有 HDT / ROT / GGA，各自更新率多少。
5. 能否提供 NMEA 输出说明书（含专有语句字段定义），这直接决定 M5 的进度。

## 执行时实测确认（标【待核实】，不预设答案）
- MapLibre：
  - 最新版本号；产品名是否仍为 `MapLibre`，类前缀是否 `MLN`。
  - 是否带模拟器切片，模拟器上 Metal 渲染是否正常。
  - 中文本地字体渲染是否生效。
  - 瓦片请求能否被 URLProtocol 拦截；是否支持 `{quadkey}`、`{bbox-epsg-3857}`、`scheme: tms`、`mbtiles://`。
- 打包：`CODE_SIGNING_ALLOWED=NO` 下 SPM 动态框架是否自动嵌入 `Frameworks/`；是否附带 `libswiftCompatibility*.dylib`。
- 网络：重签包收 UDP 广播的实际情况；`.localNetworkDenied` 检测是否可靠。
- 设备：
  - KSN11-WB / CP3-BW 的地址端口、语句、输出率与延迟；ROT 零偏量级。
  - 是否输出本船类型 5。
  - 专有语句字段。
- 在线源：OpenFreeMap、Open Waters、OSM、OpenSeaMap、MapTiler、天地图、NOAA 各自的条款、署名、配额与离线许可；天地图的密钥类型与 Referer/UA 校验。
- 数据：NOAA zip 是否带 `.001+`；Natural Earth 实际体积；GeoJSON source 能承载的要素量。
- 系统：Xcode 27 的 Swift 语言模式设置；SDK 27 的 Liquid Glass 是否让系统控件在红光夜间模式下漏出蓝光；`beginBackgroundTask` 实际给的宽限时长；直接用 IP 地址访问是否受 ATS 限制。
- 审核新增〔审 P04/P15/P17〕：MapLibre filter 中 `zoom` 是否只按整数级求值；天地图现行条款对离线缓存的规定；Open Waters 的许可与「不得用于航行」声明；蜂窝版 iPad「手动 IP、路由器留空」能否保住蜂窝上网；黄金样本各自的许可。
- 你的设备：iPad / iPhone 型号、是否蜂窝版、iOS 版本、重签用免费 Apple ID 还是付费开发者账号。

## 附注
- 开工前清理的 3 个临时派生文件已于 2026-12-06 删除。

## Gemini 审核处置记录（2026-12-06）
已核实的外部事实：KSN11-WB / CP3-BW 零售页描述（官网被机器人验证挡住）、OpenFreeMap 离线限额、WiFi 设备抢占蜂窝上网（航空同类设备厂商文档）、weather-briefing 部署目标 16.0、潮汐 37 站与最大 RMSE 20.14 cm。没查到依据的：天地图禁止离线、Open Waters 的 GPL 与禁航行声明、Gemini 给的型号名 KSN11-C PRO / CP4-ROT。

| ID | 处置 | 落点 |
| :--- | :--- | :--- |
| P01 | 采纳 | 数据质量与滤波：新鲜度按源类型分设，纯 VDO 显示「AIS 级」 |
| P02 | 采纳 | 已对齐决策、PPU 两支、风险、选购清单 |
| P03 | 采纳 | 核心算法：固定水域侧法线 + 有符号距离 |
| P04 | 部分采纳 | 船上底图策略、蜂窝上网指引；天地图禁离线待验证 |
| P05 | 采纳 | 网络接入：回环地址豁免 `.wifi` |
| P06 | 采纳 | 磁航向规则；WMM 放 v2 |
| P07 | 部分采纳 | 每源可配延迟 + AIS 秒戳估时龄；不做完整延迟补偿 |
| P08 | 采纳 | 零偏校核四项收敛条件；未标定前明示 |
| P09 | 采纳 | FMEA、±127 停用预测、后台宽限期 |
| P10 | 采纳 | S-57：DRVAL1/2、DSTR=2、SDAT/VDAT、VRPT 全字段、未更新图幅禁算 UKC |
| P11 | 采纳 | 第三方黄金样本；M1.5 后重标定 |
| P12 | 采纳 | 轮廓距离时间语义、缺尺寸 / 缺艏向退化、系泊抑制判据 |
| P13 | 部分采纳 | 会话上限 + 退出标准 + ◇ 裁剪项；不给小时数 |
| P14 | 采纳 | M0 真机重签启动验收；部署目标待你的设备信息 |
| P15 | 部分采纳 | 统一 GeoJSON 单管线；S-57 留在 v1.0（你拍板） |
| P16 | 部分采纳 | 重投影留在 v1.0（你拍板），M3 先限时验证再选路线 |
| P17 | 部分采纳 | 准入门槛表、OpenFreeMap 限额、天地图 `_w` 双层 |
| P18 | 采纳 | 统一参考点、无 ROT 降级、解析圆弧、不含流边界 |
| P19 | 部分采纳 | 竞品笔记移出仓库；默认阈值保留并写理由 |
| P20 | 采纳 | 潮汐只用连续函数、37 港、基准面核对、去气象项 |
| P21 | 采纳 | 撤 `NSAllowsArbitraryLoads`，公网源须 HTTPS |
| P22 | 部分采纳 | 10 Hz 绕开 SwiftUI 观察；App 壳 Swift 5 模式，包保持 Swift 6 |
| P23 | 部分采纳 | 滤波单一基线；驳回「单端精修」（你锁定）与「精简契约文件」（全局规则要求） |
| P24 | 采纳 | 可用性指标、「靠拢 / 离开」文字、记录保留与导出提示 |
| P25 | 采纳 | ZIP 以 EOCD 为准 |
| P26 | 采纳 | 清理移出里程碑；数据文件带 `schemaVersion` |
