# 变更日志

格式遵循 [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/)。由 `scripts/release.sh` 把 `[Unreleased]` 归档为版本段。

## [Unreleased]

### Security（2026-12-09）
- 改写历史以清除原中转域名并强推 main 与 `feat/s52-p0-baseline`（用户授权的一次性例外，哈希全部变化）；公开源码不再含原域名，中转地址由 `Local.xcconfig` 注入。服务端潮汐与海流中转均已启用 `X-Relay-Key` 口令。

### Added（潮汐中转访问口令，2026-12-09）
- 官方 485 站潮汐请求带 `X-Relay-Key`（口令存钥匙串，账户 `tideRelayKey`），「取数线路」里新增口令输入框；中转回 401 / 403 / 429 时提示「访问口令未填或不对」，不重试。**服务端 `/api/v1/tide/*` 的鉴权在 weather-briefing 项目里，尚未实现**（服务器没开鉴权时口令留空即可）。

### Changed（中转地址可配置，2026-12-09）
- 潮汐 / 海流中转的默认地址不再硬编码：由 `App/Config/Base.xcconfig`（默认空）+ 本机 `Local.xcconfig`（已 .gitignore，样例见 `Local.xcconfig.example`）经 Info.plist 注入；空 = 不用中转（潮汐回退离线 37 港调和，海流回退 Open-Meteo Marine）。App 内「取数线路 / 中转」输入框仍可手改。已推送的旧历史里仍含原域名（未改写历史）。

### Changed（公开源码，2026-12-09）
- 用户决定公开源码于 https://github.com/kingnar/Navi-Copilot：「关于」页加源码链接；README / Info.plist / THIRD_PARTY_NOTICES 里与 GPL v3 冲突的「保留所有权利」改为按 GPL v3 发布。

### Added（P5 增量二：B4–B6，2026-12-09）
- **B4 水深点细节（SNDFRM02）**：扫测水深（TECSOU 含 6）数字上加括线、低可靠度（QUASOU 3/4/5/8/9、STATUS 18、QUAPOS 2..9）加虚圈、干出值用下划线代替负号；标记取法来自 OpenCPN `SNDFRM02`（GPL-2+），图形为示意，**具体形状待核实**。模拟器已验括线与虚圈（样例数据里没有此类水深点，用注入的合成点验证）；下划线同一代码路径，未单独见到。
- **B5 尺寸体系**：新增「符号与线宽尺寸」三档——紧凑（原目测值，默认）/ 适中 / S-52 实物尺寸（0.32 mm/像素、1 pt≈1/160 英寸近似，**未按机型取 ppi**）；线宽与复合线型高度随档位同比缩放。文字大小暂不随档位变化。
- **B6 航海员选项**（「电子海图」设置里）：简化 / 纸海图点符号（缓存同存两套）、平直 / 符号化边界（面按「平」表取填充与边线）、浅水图案 DIAMOND1、等深线数值标注（默认开）、数据质量区 CATZOC（M_QUAL 图案 + 虚线界）。均只改样式，不重建缓存。
- `cacheVersion` 37 → 38；S57Kit 测试 89 项。
- **补完**：文字大小随尺寸档取 1 / 1.2 / 1.5 倍（非 mm 换算）；干出下划线已在模拟器见到；新增固定视口清单 `docs/testdata/viewports.tsv` 与批量截图脚本 `scripts/shoot_viewports.sh`（C 批的对比集部分，NOAA 对照图仍需人工补；S-64 可得性与许可【待核实】未接入）。

### Added（P5 增量：A1–A6、B1–B3，2026-12-08）
- **OBSTRN04 / WRECKS02 线、面分支**（移植自 OpenCPN `s52cnsy.cpp`，GPL-2+）：`S57Hazard.evaluateShape`；障碍物 / 沉船面与线按水深与水位给色、图案（FOULAR01 等）、低精度线与水深值标签；DEPVAL01 未实现【待核实】。
- **缺失图案补齐**：`gen_s52_tables.py` 把图集位图图案以 `AP|名` 收入 `symbols.json`（FOULAR01 / CROSSX02 等）；LC NEWOBJ01 / ARCSLN01 在 OpenCPN 数据里不存在，未补。
- **未知物标兜底**：查找表无该类物标时按 `######` 条目画；NEWOBJ 无符号时画问号（QUESMRK1）。
- **SY 解析容错**：`SY(名;TE(…)` 缺右括号不再丢符号。
- **TOPMAR01 顶标**：`S57Topmark` 按 TOPSHP 与宿主（浮标 / 灯船）选符号。
- **超比例尺（DATCVR01 部分）**：每图一层 M_COVR 面铺 `AP(OVERSC01)`，minzoom 由编制比例尺换算（阈值取 1 倍【待核实】）；覆盖界限画 `LC(HODATA01)`。
- **面文字**：SEAARE / LNDRGN / BUAARE 等面在内部点出文字（优先级低于点要素）。
- **TE / TX 版式**：`TextRule` 解析 hjust / vjust / xoffs / yoffs / 颜色，图层按版式设锚点、偏移与文字色。
- **SBDARE 底质文字**：`S57Seabed` 把 NATSUR / NATQUA 译成缩写；码值已对 OpenCPN 数据核对，**缩写与组合写法凭 INT 1 记忆，【待核实】**。
- `cacheVersion` 30 → 37；S57Kit 测试 88 项。覆盖统计：手写层之外 6099 个要素，有表达者由约 89% 升至约 93%（脚本粗算，不代表画得对）。

### Added（P4 补齐，2026-12-08）
- **显示类别过滤覆盖手写图层**：DEPARE / LNDARE / COALNE / DEPCNT / SLCONS / BRIDGE / SOUNDG 等要素按查找表写入 `dc`，「基本」档只剩水深面、陆地与岸线（模拟器已验）；`cacheVersion` 现为 30。
- **QUALIN01 改为替换**：COALNE / SLCONS 线与 LNDARE 边界中 QUAPOS 2..9 的边不再画原线，改画 LOWACC21 线型（模拟器已验）。
- **线 / 面 SY 多符号与旋转**：`S52PointLookup.Match.symbols` 解析全部 `SY(名[,旋转])`；线中点与面中心各至多 2 枚，旋转取固定角或属性（单测 `MultiSymbolTests`；样例数据里没有此类要素，渲染未见实物）。
- **水深点小数下沉**：整个水深值按名字即时绘成图（`SND|A/B|整数|小数`），小数缩小并下沉（SNDFRM04 的下标效果），模拟器已验。
- 修复：启动参数 `-s52DisplayCategory` 为字符串，原先读不到而退回默认。

### Changed
- **图幅叠放顺序（P1b-3）**：同一用途级别内按编制比例尺分母降序绘制（大比例尺、更详细的图幅在上），重叠处由更详细的图幅盖住。

### Added（P2 水深表达）
- **S-52 水深面着色（P2）**：水深面按 SEABED01 逻辑分层（DEPIT / DEPVS / DEPMS / DEPMD / DEPDW），支持两色 / 四色；浅水等深线（默认 2 m）、深水等深线（默认 30 m）与四色开关在「海图」页「水深着色（S-52）」可调；颜色来自生成的 `App/Sources/Map/S52Palette.swift`（OpenCPN 数据，GPL，仅个人自用，分发前须替换）。
- **动态安全等深线（DEPARE03）**：`S57Dataset.depthEdges` 在相邻水深面共享边上输出 `_SE` 线要素（两侧浅 / 深值、是否邻陆），`S57DepthEdge.isSafetyContour` 与图层谓词同一组条件；数据里没有该值的 DEPCNT 时也能画出安全等深线。
- **水深点（SNDFRM04 部分）**：数值按规则取整 / 保留一位小数（≥31 m 截断取整），深于安全水深用 SNDG1、不深于用 SNDG2。`cacheVersion` 5 → 6，S57Kit 新增 DepthEdgeTests / SoundingLabelTests。
- 未做（延后 P3）：DIAMOND1 图案、干出水深下划线、低精度圈、孤立危险物符号；DRGARE 缺 DRVAL1 的取法为【待核实】。

### Added（P3a 点符号管线）
- **S-52 点符号（P3a）**：`S52PointLookup`（S57Kit）按 PresLib 规则匹配「物标 + 属性 → 表达指令」（属性多者优先、空值 = 须存在、`?` = 须不存在、列表型逐项一致，解析 `SY(名,旋转)` / `CS(名)`）；`scripts/gen_s52_tables.py --symbols` 生成 `App/Resources/S52/{symbols,lookups-s52}.json` 与三张调色板图集；App 按主题裁出符号并补齐画布使枢轴点居中，注册为 MapLibre 图标，新增 `sym` 图层（浮标、立标等点要素），旧圆点只给无符号的要素兜底。`cacheVersion` 6 → 7，S57Kit 测试 42 → 48。
- 已知缺口（P3b / P3c）：`CS(LIGHTS06)`（灯质符号与扇区）、`CS(OBSTRN04 / WRECKS02)`（危险物与孤立危险物）、SNDFRM 符号、点要素文字标注、显示类别过滤。仍显示圆点的是这些。
- 修复：个别图集条目（如 ARPSIX01，枢轴缺失）会渲染成 0×0 图，`setImage` 抛 C++ 异常导致启动崩溃，现在跳过。

### Added（P3b 危险物）
- **水下危险物符号与孤立危险物（P3b）**：新增 `S57Hazard`（S57Kit），转述 OpenCPN `s52cnsy.cpp` 的 `OBSTRN04` / `WRECKS02` 点分支：按 VALSOU / WATLEV / CATWRK / CATOBS 选 DANGER01·51·52·53、OBSTRN01·03·11、UWTROC03·04、WRECKS01·04·05、LNDARE01，并算出比较深度 `dv`；沉船有 VALSOU 时按安全等深线在 DANGER51 / 52 间切换。孤立危险物（UDWHAZ）：候选（EXPSOU ≠ 1 且非干出）写 `iso`，并记录所在 DEPARE / DRGARE 的最大 DRVAL1（`hostD1`，内环用奇偶规则）；渲染时 `dv ≤ 安全等深线 且 hostD1 ≥ 安全等深线` 才画 ISODGR51，安全等深线调整即时生效。`cacheVersion` 7 → 8，S57Kit 测试 48 → 55。
- 未做：QUAPNT01 低精度圈、水深值文字（SNDFRM02）、线 / 面危险物（DOTT / DASH 线型）、UDWHAZ 对线状深度对象 `DRVAL2 < 安全等深线` 的判定（OpenCPN 取法依赖空间查询）；EXPSOU=1 的危险物不会晋升孤立危险物。旧金山湾样例里候选点的 `hostD1` 都不到 10 m，故未在模拟器里直接看到 ISODGR51，只由单测与数据检查覆盖。

### Added（P3c 灯）
- **灯符号与扇形灯弧（P3c）**：新增 `S57Light`（S57Kit），转述 OpenCPN 的 `LIGHTS06`（`LIGHTS05` 直接转调）：按 COLOUR / CATLIT 选闪光符号 LIGHTS11（红）/ 12（绿）/ 13（白·黄·橙）/ LITDEF11、航空灯 LIGHTS82、LIGHTS81；非扇形与全向灯统一画闪光符号并旋转 135°（与 IHO 一致，不取 OpenCPN 对 VALNMR ≥ 10 画圆弧的做法；方向灯 / 莫尔灯也画闪光符号而不画问号，偏离 OpenCPN）。扇形灯（SECTR1/2 张角 ≥ 1° 且 ≠ 360°）按 LITRD / LITGN / LITYW / CHMGD 画弧加两条虚线腿线，弧半径按 VALNMR 分 10 / 15 / 20 mm、腿线 25 mm，起点方位 = SECTR1 + 180°；LITVIS 为 3 / 7 / 8 时改画细黑弧。弧图经 MapLibre `didFailToLoadImage` 按名字即时绘制，主题切换时清除重画。调色板新增 LITRD / LITGN / LITYW / CHMGD / OUTLW。`cacheVersion` 8 → 10，S57Kit 测试 55 → 59。
- 未做：模拟器旧金山湾视口内没有扇形灯，扇形弧只由单测与图名绘制路径覆盖，**未目视**；多个灯同位置时的扇区叠放半径扩展、灯质文字的 IHO 简写规则、SNDFRM 水深文字、QUAPNT01、线 / 面危险物线型、点要素文字仍待做。

### Added（P3d 文字）
- **点要素名称与水下危险物水深值（P3d）**：`S52PointLookup.Match.text`（`TextRule`）解析查找指令里的 `TE('格式','属性',…)` / `TX(属性,…)`，按格式渲染 OBJNAM 等属性（`%s`、`%4.1lf` 一类）；浮标、灯、立标等名称以及障碍物 / 礁石 / 沉船的 VALSOU 数值（按 SNDFRM04 的位数规则，深度 ≤ 安全水深用 SNDG2、否则 SNDG1）作为新增文字层显示，孤立危险物不另写水深值。`cacheVersion` 10 → 11，S57Kit 测试 59 → 61。
- **未做 QUAPNT01 低精度圈**：QUAPOS 是空间记录（节点 / 边）上的属性，当前解析只合并要素记录的属性，须先在 `S57Cell` 读 VRID 的 ATTV 并随几何传到要素，另立一步。文字标注当前为统一右侧偏移、未按 S-52 文字组与显示类别过滤。

### Added（P3e 空间记录属性与低精度圈）
- **空间记录属性（P3e）**：`S57Cell` 现在解析节点 / 边的 `ATTV`（原始字节，更新时同要素属性一样合并），`S57Dataset` 把点要素所引用节点上的 `QUAPOS` 并入要素属性（要素记录里已有则不覆盖）。真实样例 11 幅里 9 幅有带 QUAPOS 的点（最多 77 个）；基础图幅与更新后输出的黄金摘要不变（黄金转储排除 `QUAPOS` 行，由新增 `QuaposTests` 单独断言「只并入点要素、取值在 1…11」）。
- **低精度圈 QUAPNT01**：新增 `S57Quality`，QUAPOS 为 2…9 的水下危险物（OBSTRN / WRECKS / UWTROC 点）叠加 QUAPOS01（4，近似）/ QUAPOS02（5，不确定）/ QUAPOS03（7、8，报告）或低精度问号；OpenCPN 的 `LOWACC03` 图集里没有，改用同族 `LOWACC01`。模拟器里已看到 PA 标记。`cacheVersion` 11 → 12，S57Kit 测试 61 → 64。
- 未做：QUALIN01（线要素边上的 QUAPOS 线型）、QUAPNT01 对灯 / 浮标等其他点要素的应用（OpenCPN 只在 OBSTRN04 / WRECKS02 里调用它）。

### Added（P4p QUALIN01 与 P5 基线）
- **QUALIN01 低精度边（P4p）**：边（空间记录）上的 `QUAPOS` 现在被解析（`Edge.quapos`）；`COALNE` / `LNDARE` / `SLCONS` 里 QUAPOS 为 2…9 的边另输出一条 `LC|LOWACC21` 复合线型要素（`S57Feature.lowAccuracy`），叠在原线上（S-52 是替换原线，这里为叠加）。样例数据 6 幅图里有 QUAPOS=4 的边共约 970 条；模拟器（37.8211, -122.3302, z17）可见海岸线的低精度点划标记，未与 NOAA 对比。`cacheVersion` 25 → 26。
- **P5 基线与 GPL 清单**：新增 `docs/spec/S52_P5_REPORT.md`——每幅 39 个图层（312 层 / 8 幅）、GeoJSON 共 86.2 MB / 34 618 个要素、模拟器 60 fps（非真机，未用 Instruments）；列出全部 GPL 派生资产与三条替换路线（按 GPL 开源 / IHO 原文派生 / 净室自制），**未执行替换**，须用户选定来源；`THIRD_PARTY_NOTICES.md` 中过期的 `lookups-point.json` 已改。
- 未做：多行文字（多条 TE）在点文字层的版式（样例数据里没有点要素带多条文字，未能验证）；真机性能测量。

### Added（P4o 多条文字规则）
- **一个要素多条 TE / TX（P4o）**：`S52PointLookup.Match.texts` 保留指令里的全部文字规则，`renderTexts` 把非空的按顺序用换行连接（如桥梁的「clr cl …」「clr op …」两行）；点 / 线要素的 `lbl` 都改用它，`tg` 取第一条的文字组。1 个单测。`cacheVersion` 24 → 25。仅单测与构建验证，未在模拟器里看多行文字的版式（点文字层默认居中换行行为未核对）。
- **仍未做**：`QUALIN01`（需解析边 `ATTV` 的 QUAPOS，当前只有点的）；P5 的 GPL 数据替换（分发前硬性前置，须先定数据来源）。

### Added（P4n 线要素中点符号）
- **线中点符号（P4n）**：查找表线要素的 `SY(..)`（WATTUR02 水流 / SNDWAV02 沙波 / GATCON 闸门 / RDOCAL02 无线电呼叫点等）经 `asym` / `asymRot` 在线的长度中点另输出点要素；`S57GeoJSON.lineMidpoint`（取最长线按长度一半定位，1 个单测）。模拟器（37.8296, -122.3608, z16）可见 WATTUR02 波纹符号；未与 NOAA 同视口对比。`cacheVersion` 23 → 24。
- **仍未做**：同一线要素多条 TE（只取第一条）；`QUALIN01`（需解析边 `ATTV` 的 QUAPOS）；P5：性能评估与用可分发数据替换 OpenCPN 的 GPL 数据（符号表 / 查找表 / 调色板 / 光栅符号），后者是分发前的硬性前置，需另行决定来源。

### Added（P4m 线要素文字）
- **沿线文字（P4m）**：查找表线要素的 `TE / TX`（推荐航迹 RECTRC、航向线 NAVLNE、深水航路中心线 DWRTCL、RCRTCL 等的「057 deg」）经 `lbl` / `tg` 写进线要素，新增沿线放置的文字层 `ltext`（`symbol-placement: line`，同样受 SCAMIN、显示类别与文字组开关控制）；点文字层改为只吃点要素（`$geometryType == 'Point'`）。`cacheVersion` 22 → 23。模拟器在 Oakland Outer 附近（37.8065, -122.345, z16）验证：推荐航迹旁出现「057 deg」并沿线旋转；未与 NOAA 同视口对比。
- **未做**：线要素上的 `SY`（RDOCAL02 / SNDWAV02 / WATTUR02 等线中点符号）、多条 TE 同一要素只取第一条、`QUALIN01`（需要解析边的 QUAPOS 属性，当前只解析了点的）；这些列入 P4n。

### Added（P4l 水深点 SNDFRM04）
- **水深点整数 / 小数分写（P4l）**：`S57GeoJSON.soundingParts`（1 个单测）把水深点拆成 `sw`（整数）与 `sf`（一位小数）；水深点层用 `MLNAttributedExpression` 把小数部分缩到 0.7 倍字号（MapLibre 7.1.0 富文本只有字体 / 字号比例 / 颜色三种属性，没有基线偏移，所以是「缩小」而非真下标）。Embarcadero 视口（z15）：`7₃`、`14₉` 形式与 NOAA 的整数 + 小数下标一致，仅小数没有下沉。`cacheVersion` 21 → 22。
- **评估后不迁移的手写图层**：DEPCNT02（安全等深线与浅 / 深水等深线逻辑已由 `depthEdges` 与 `S52` 水深面表达，查找表只给 `CS(DEPCNT02)` 占位）与 COALNE（手写层与查找表 `LS(DASH/SOLD,1,CSTLN)` 视觉等价）迁移收益低、会动到深度着色，保持手写；`QUALIN` / 线上 `SY` / `TX` 仍待做。

### Added（P4i 文字组开关）
- **文字组开关（P4i）**：查找表 `TE / TX` 的文字组号经 `tg` 写进点要素；「海图」页「显示类别」里新增「显示全部文字」（默认开）。关闭后点要素名称层只留 `tg < 20` 的文字。阈值已按 OpenCPN `s52plib.cpp` 的 ImportantTextOnly 规则改为「组号 < 20 才显示」（组号 ≥ 20 隐藏；此为 OpenCPN 实现，非 IHO 原文）；样例数据里出现的组号只有 21（灯浮标名）、26（陆地区域名）、29（泊位名）、31（高程），所以关闭后这批文字都会隐藏。关闭态已在模拟器验证（`-s52ShowAllText NO`）：灯名消失、露出灯质标签；手写 `labels` 层（P4k）也接入开关：关闭后泊位名（组 29）与灯质（组 23）隐藏，桥梁净空保留。`cacheVersion` 20 → 21。
- 未做：手写图层并入查找表（DEPCNT02 / COALNE / DEPARE）与 SNDFRM04 水深点符号化，留待 P4j。

### Added（P4h RESTRN01 与显示类别）
- **RESTRN01（P4h）**：`S57Restrict.restrn01`（只按 RESTRN 选符号，移植 RESCSP01，1 个单测）；ACHARE 等面同时有 `SY(..)` 与 `CS(RESTRN01)` 时输出两个中心符号（`asym` / `asym2`）。
- **S-52 显示类别**：查找表的类别经 `dc`（0 基本 / 1 标准 / 2 其他）写进要素，通用线 / 面 / 点符号层谓词追加 `dc == nil OR dc <= 设定`；「海图」页新增「显示类别」分段（基本 / 标准 / 全部），**默认「全部」**（NOAA ENC Online 对照时码头名称、沼泽 / 岩石图案、警戒圈都显示，选「标准」会让这些消失）。手写图层（水深面、陆地、等深线、码头等）不受影响。`cacheVersion` 19 → 20。
- 未做：文字组（TX 的 text group）单独开关、按显示类别过滤水深点与手写图层、与 NOAA「标准 / 全部」两档逐项对比。

### Added（P4g 面中心符号）
- **面要素的中心符号（P4g）**：`S57GeoJSON.interiorPoint`（多条水平扫描线取最宽内部线段中点，凹形 / 带洞面保证落在面内，3 个单测）；查找表里面要素的 `SY(..)` 与 RESARE02 选出的符号（ENTRES / ACHRES / FSHRES / RESTRN / INFARE / CTYARE / RSRDEF）经新属性 `asym` 在面内部点另输出一个点要素（属性 `sym`），复用现有符号层。Embarcadero 视口（37.8035, -122.4, z15）对 NOAA：Pier 27 旁的粉色限制 / 警戒符号出现并与 NOAA 位置一致。`cacheVersion` 18 → 19。未做：符号随面积缩放或多个大面重复摆放、中心符号的显示类别过滤、RESTRN01 对 ACHARE 的符号选择（仍用查找表自带 SY）。

### Fixed（P4f 区域符号线不缠海岸）
- **警戒 / 限制区边线不再沿海岸缠绕（P4f）**：这些区域在码头处挖有陆地内环，边线（MASK=2，合法数据）与 LNDARE 共边，复合线型把码头一圈缠满，NOAA 同视口不画。`S57Feature` 新增 `boundaryOnShore`（与 `boundary` 一一对应、是否与 LNDARE 共边），GeoJSON 对 CTNARE / PRCARE / RESARE / ACHARE / CBLARE / PIPARE / MIPARE / DMPGRD / FAIRWY / TSS 等区域符号类不输出共岸边（只改生成的边线要素，不动 `boundary` 本身与面几何）。`cacheVersion` 17 → 18。Embarcadero 视口（37.8035, -122.4, z15）对 NOAA：码头一圈洋红线消失，PRCARE 圆形符号保留。此规则是按 NOAA 渲染结果反推的启发式，非 S-52 条文。

### Added（P4e RESARE02 与 SCAMIN 门控）
- **RESARE02 限制区（P4e）**：`S57Restrict.resare02`（S57Kit，纯逻辑，4 个单测）移植 OpenCPN 的限制区符号 / 边界选择（ENTRES / ACHRES / FSHRES / RESTRN / INFARE / CTYARE / RSRDEF 与 RESARE51 / FSHRES51 / CTYARE51 边界）。当前 App 只用其「平边界」输出 `LS(DASH,2,CHMGD)`（S-52 ECDIS 默认），中心符号与符号化边界留作后续。ACHARE 的 RESTRN01 仍只走查找表自带的虚线边。
- **SCAMIN 门控**：此前只有水深点按 SCAMIN 分桶，其余通用线 / 面 / 点符号一律显示。现在图层谓词追加 `zb <= 当前缩放桶`（MapLibre 7.1.0 的 filter 不支持 `["zoom"]`），缩放桶（0 / 10 / 12 / 14 / 16 / 18）变化时 `MapController` 重设谓词。`cacheVersion` 15 → 17。
- 未解决：Embarcadero 视口（z15）沿码头与海岸仍有洋红色复合线型缠绕，来自 `PRCARE51`（`zb` = 0，边线贴着海岸），NOAA 同视口没有；待查是否应按 MASK 或显示类别剔除。

### Changed（P4d SLCONS03 与 AP 对比）
- **SLCONS 按 SLCONS03 画（P4d）**：海岸建筑面不再填充（此前的半透明灰蓝填充在陆地上叠出暗色块，与 NOAA 不符），边线按 `CONDTN` 1 / 2 或 `WATLEV` 3 / 4 画虚线、其余实线（新图层 `slconsDash`）。Quarry Point 视口（37.8624, -122.4189, z16）对 NOAA：MARSHES1 / RCKLDG01 面图案位置与形状、码头虚线轮廓、渡轮 / 电缆线型一致；灯符号为绿色方块 + 扇形，NOAA 为黑色灯柱 + 绿色扇形，未改。

### Fixed（P4c 复合线型对比 NOAA）
- **复合线型过小 / 只剩细线（P4c）**：MapLibre 的 `line-pattern` 只显示线宽范围内的图案，原先线宽取默认 1，渡轮线（FERYRT01）与电缆区（CBLARE51）只露出中间一条细线。现按线型图高度写 `lcW` 作为线宽，`cacheVersion` 14 → 15。旧金山 Embarcadero 视口（37.804, -122.393, z16）与 NOAA ENC Online 对照：渡轮船形符号、电缆区符号序列的形状、朝向与间距一致，洋红斜线面图案也一致。

### Added（P4b 面图案与复合线型）
- **HPGL 矢量图案 / 线型（P4b）**：`gen_s52_tables.py` 解析 chartsymbols.xml 的 25 个面图案（`AP`）与 59 个复合线型（`LC`）矢量定义，输出 `App/Resources/S52/hpgl.json`；S57Kit 新增 `S52Hpgl`（纯指令解析，笔号 → 色名）与 `Match.pattern` / `complexLine`；App 的 `S52HpglImages` 用 CoreGraphics 按当前主题栅格化（32 HPGL 单位 = 1 符号像素，错排图案两行偏半格，线型竖直居中），经 `didFailToLoadImage` 按名 `AP|…` / `LC|…` 即时供图。新增面图案层 `gpat` 与线型层 `glc`；FAIRWY / NAVLNE / RECTRC / TSSLPT / TSSBND / ACHARE / RESARE / CTNARE 退出手写图层，改走查找表。`cacheVersion` 13 → 14。模拟器在旧金山码头视口验证无崩溃、基础图层与 P4a 一致；样例数据里的 AP 主要是 MARSHES1 / RCKLDG01 / AIRARE02，尚未与 NOAA 逐图案对比。

### Added（P4a 通用线 / 面）
- **查找表驱动的线与面（P4a）**：`scripts/gen_s52_tables.py` 现在一并输出线（Lines）与面（Symbolized / Plain）查找表（文件改名 `App/Resources/S52/lookups-s52.json`，含点 / 线 / 面），`S52PointLookup.Match` 新增 `areaColour`（`AC`）与 `line`（`LS(SOLD|DASH|DOTT,宽,色)`）；`S52Palette` 改为三个主题的**全部**色名（静态常量，只构建一次）。S57 要素经 `S52Symbols.shapeProperties` 写入 `ac` / `lsP` / `lsW` / `lsC`（面的线型只放在 `_edge` 线要素上，填充色只放在面上），App 新增通用面填充层 `gfill` 与三条线层（实线 / 虚线 / 点线，线宽 = lsW × 0.6）；颜色用 `NSExpression(forMLNMatchingKey:)` 按色名映射。已由手写图层负责的物标（DEPARE、LNDARE、DEPCNT、COALNE、SLCONS 系、FAIRWY 系、RESARE 系、BRIDGE / CBLOHD 等）不走通用层。`cacheVersion` 12 → 13。旧金山码头视口对 NOAA ENC Online：建筑群与建成区的棕色填充及轮廓线与之一致。
- 未做（P4b）：`AP` 面图案（DIAMOND1、MARSHES1、DQUALA11 等）、`LC` 复合线型（RESARE / ACHARE 的符号线、PIPSOL、FERYRT）、`CS` 线 / 面过程（DEPCNT02、SLCONS03、RESTRN01、COALNE 的 CS 分支）、线 / 面物标上的 `SY` 符号与 `TX` 文字、手写图层改查表。

### Added
- **M_COVR 数据覆盖（P1b-2）**：新增 `S57Coverage`（`CATCOV=1` 有数据面、`CATCOV=2` 无数据洞，射线法判点）；`ChartInfo` 记录覆盖范围，`cacheVersion` 4 → 5（旧图幅启动时自动用已保存的基础图幅与更新重建）；净空计算（UKC）门禁的 `activeChartDatumNote` 与图幅提示改按 M_COVR 判定本船 / 地图中心所在图幅，不再把外包框内的无数据区当成有图。
- **海图更新文件导入与应用（P1b-1）**：导入 ZIP / 单文件里的 `.001+` 现在会保存到本地并应用（`ChartStore` 用 `S57Cell.applyAll` 按序号依次应用，遇到第一个失败即停）；支持只含更新文件的包并入已有图幅；失败或缺失的更新记入 `unappliedUpdates` 与 `updateNote`，图幅仍可用但继续被净空计算（UKC）门禁拦截；无新进展的更新包不会改动原图幅。DEBUG 新增启动参数 `-debugImportCharts "a.zip;b.001"` 供模拟器验收。
- **S-57 更新应用（P1a）**：`S57Dataset` 拆为两阶段——记录层 `S57Cell`（解析 `.000`、保留原始属性字节与指针）+ 几何组装 `S57Dataset(cell:catalogue:)`；新增 `S57Cell.apply(update:)` / `S57Dataset(base:updates:catalogue:)`，支持 RUIN 插入 / 删除 / 修改、VRPC·SGCC·FFPC·FSPC 指针与坐标操作、ATTF 的 0x7F 删属性；Fail-Closed（UPDN 跳号 / 重复、EDTN 不符、跨图幅、RVER 不连续、悬空引用均整份拒绝并保持原状）。以 7 幅真实 NOAA 图幅回归：基础图幅输出与重构前逐字节一致（黄金 SHA256），更新后要素净增量与原始字节统计一致、环全部闭合。S57Kit 测试 27 → 34。
- `scripts/gen_s52_tables.py`：从 OpenCPN `chartsymbols.xml`（GPL，个人自用）生成 S-52 调色板与查找表 JSON（默认写 `build/s52/`，不入库；校验必需色名与 DEPARE 条目）。

### Docs
- **S-52 演进 P0 取证**：新增 `docs/spec/S52_PORTRAYAL_SPEC.md`（IHO 原文取得情况与缺口、NOAA ENC Online 参数字典、基准截图四要素规程、OpenCPN 颜色表与 CSP 转述、IHO 官方 S-101 表达目录中 SEABED01/DEPCNT03/SNDFRM04/UDWHAZ05 等 CSP 转述、NOAA 并排核对兜底）；`docs/testdata/README.md` 增补旧金山湾跨使用带 + `.001+` 更新测试集及 SHA256；`THIRD_PARTY_NOTICES.md` 登记 NOAA 数据、IHO 文档、OpenCPN（GPL，用户决定先用，仅个人自用、分发前须替换）与 IHO S-101 目录（无 LICENSE，仅转述）。无业务代码改动。

## [0.9.20] - 2026-12-08

### Fixed（Claude Code 复核补修）
- **0.9.20 复核补修（C-01 ~ C-17）**：新增 `PipelineMode`（live/demo/replay）统一闸门，演示 / 回放不再写本船档案、航迹、航线、锚更与录制，停止演示时重置管线；`lastOwnMMSI` 回退限 12 h 并标注「未确认」；锚更新增 GNSS 丢失告警（10 s 宽限、可确认静音）、启用失败提示常驻可关、出链 ±10 m 联动半径；海图 / 航线 ZIP 收紧上限、海图原子替换、日志 100 MB 门禁；探测瓦片不再落盘密钥 URL、删除自定义源清 Keychain；传输缓冲封顶 4096；DPT 拒负水深、HDM 有限性校验；relay 全局锁加超时（503）。测试 254 → 263。

### Fixed
- **0.9.20 交叉审核全量加固（24 项：S0 3 / S1 13 / S2 8）**：
  - **跨模式状态隔离（S0）**：演示船与日志回放不再写入实船 MMSI 档案库 `ownships.json` / `lastOwnMMSI`、不再污染历史航迹 `track.json`、回放不再推进实船航线或触发走锚/XTE 声音。
  - **无效数据与告警闭环（S0）**：本船 `mapFrame` 缺 SOG 或在航缺 COG 时不再伪造 `0` / `000°` 参与 CPA 结算，空速度不再阻断 `posOLS` 兜底；STS 并靠目标船过期/丢失正式走 `BerthMonitor` `dataLost` 通道（不再静默复位）。
  - **海图与解码安全（S1）**：`S57MapLayer` 与 `MapController` 拆出 `raster-base-anchor`，确保不透明栅格底图不再压盖 S-57 电子海图（N-68 确证修复）；修复 ISO 8211 末尾 `.text(nil)` 1024 倍放大漏洞、`S57Dataset` 越界 WGS-84 坐标与 MultiPolygon `bbox` 漏算、`ChartStore` 重建隔离误判与死循环。
  - **导航与传输稳健性（S1/S2）**：修复 `LineFramer` 切碎 Tag Block、收紧 `THS` 模式与 NMEA 角度/速度有限性检查、`AISLongRange` 越界校验、`AISAssembler` 时基传入与淘汰策略、`AnchorWatch` 参照天线几何半径修正（`toBow + 80 + 35`）、`TideSection` 回退基准面自动复位与 12 kn 警示、`TCPSource` 握手里出站排队、`ReplayEngine` 长间隔物理时钟连续推进、`TileInterceptor` 禁用磁盘 `NSURLCache` 明文落盘密钥、`ocean-relay` 可信代理 `X-Forwarded-For` 与跨 180° 日界线支持。

## [0.9.19] - 2026-12-08


### Added
- 「录制数据」与「日志与回放」（0.9.18，对标 CaptMate 行为，净室自写）：地图右侧录制开关 + REC 计时胶囊；日志列表（导入 `.nmealog`/CaptMate 式/纯 NMEA 文本、回放、导出、重命名、删除）；回放控制（0.5–10×、循环、可拖拽 seek 带 60 s 预滚、暂停）；回放期间实时源与录制暂停并在停止后自动恢复；橙色回放横幅。

- 对标 SEAiq Pilot 5.8.2、CaptMate 2.3.104 与 CMNS COPILOT 4.0.8 全量加固与双端重构（0.9.17）：
  - **数据链路与传感器**：新增 BLE 蓝牙串口源（`0xFFE1` / Nordic UART）、第二路并发辅助源（Extra）、NMEA `ZDA`/`VBW`、PPU 专有状态插件、AIS Type 4/9/14/21（实体/虚拟航标 AtoN）及目标 30 点尾迹、列表距离/搜索过滤与详情操作（定位/设为 STS）。
  - **操纵与靠泊**：新增扫海宽度（Swept Path + 漂角）、试验 ROT（±30°/min + 转弯半径）、停船时间/距离估算（60 s 滑窗）、本船等距圈、EBL/VRM 测距线、机动/过境一键预设；新增航线 Wheel-Over Line（WOL）与锚泊值班（Anchor Watch）；靠泊支持 15% 肩点/四角切换、250 m/30° 优选、Centerline 对中（≤100 m）、STS 并靠他船、GPX 导入与 `cm/s | m/s | kn` 单位切换。
  - **S-57 与双端界面**：补齐 `DRGARE` 疏浚区着色、`SLCONS`/`BERTHS`/`FAIRWY`/`BRIDGE`/`RESARE`/AtoN 全要素图层、海图点击拾取物标属性卡及 `SLCONS` 2.5 m 共线简化一键提泊位线；拆分 `AppCoordinator` 与 `S57MapLayer`/`AISMapLayer`/`NavToolsLayer`，支持高温自动降帧、iPad 横屏分屏与 iPhone 3 档可折叠靠泊抽屉。

- 本船图形重做（0.9.16，对标 SEAiq 帮助文档与 CaptMate 行为，净室自写）：新增统一运动学 `ShipKinematics`（闭式圆弧、支点）与纯逻辑图形生成器 `OwnShipGraphics`；艏向线改固定 2 nm；航迹矢量从船体中心出发，按矢量时间 T（1/3/6/12/30 min，主屏快调条）定长并打刻度，转向且 ROT 时龄 ≤ 15 s 时弯曲（实线至 90°，淡点至 135°），否则直线（可强制「直线」）；助泊模式首 / 中 / 尾画计入 ROT 的预测弧线 + 箭头 + 30 s 刻度；支点十字与仪表「支点距首」；预测校核（15/30/60 s，平均位置 / 艏向误差）；`MapController` 拆出 `OwnShipLayer`，显示设置收进 `DisplayPrefs`；删除 0.9.15 的「船长增益」矢量。新增 35 个测试。阈值均未经实录标定，红光真机辨识与真实插头 ROT 时龄未验证。

- 运动趋势与速度矢量（0.9.15）：新增 `MotionTrend` / `TrendTracker`（有旋转取旋转方向、无旋转取漂角方向，带迟滞）与 `ShipVectors`。航行模式艏向线与航迹线按趋势变色（平稳 = 本船色，向右 = 绿 + 点线 + 单侧倒钩，向左 = 红 + 短划线 + 倒钩，趋势强加粗），线长 = SOG × 6 min（等比例）；助泊模式线长改为「速度 × 船长 / V_ref」放大（默认 1 船长 = 0.5 m/s，设置可切 0.3 / 0.2），5–30 cm/s 的低速也肉眼可见，单条封顶 2 倍船长、低于 2 cm/s 不画；有旋转趋势（|ROT| ≥ 2°/min，ROT 无 / 过期 / ±127 时不画）时，船首 / 船中 / 船尾各画一条按整体运动 + 旋转合成的速度矢量，横向分量向右舷绿、向左舷红（死区 3 cm/s），速度值每 1 秒刷新、起点随船体每帧跟随；地图下方常显比例说明；新增 13 个测试。阈值与比例均未经实录标定，红光下的辨识未做真机验证。
- 本船静态信息默认全自动（0.9.13）：解析本船 VDO 的 AIS 类型 5 / 24（船名、MMSI、船长船宽、天线 A/B/C/D、吃水），自动取用并按 MMSI 缓存；手填降为备选，设置页「本船」可切「自动（AIS）/ 手动」，两者分开存放、互不覆盖；自动值过合理性检查才采用；数据源页新增「本船数据获取」清单（位置、航速航向、艏向、ROT、船名、尺寸、天线位置、吃水逐项显示来源 / 等待 / 缺失），靠泊页加尺寸来源角标，潮汐页吃水自动取 AIS；演示船发出两片 VDO 类型 5；新增 11 个测试。真实插头是否输出类型 5 / 24 未验证。

- 中转服务鉴权（审 P03）：服务端可选共享口令（`RELAY_TOKEN` + `X-Relay-Key`，常量时间比较、错误口令限次）、单来源 IP 限流（20 次 / 分钟）、线程安全限流器、错误响应脱敏；App 天气页「浪 / 海流中转地址」下新增访问口令输入（存钥匙串，随请求带头）。服务端默认不启用鉴权，部署与启用步骤见 `server/ocean-relay/README.md`
- 告警分级冗余编码（红光 / 单色下不再只靠颜色）：AIS 图标——危险=实心环+外衬圈、注意=虚线环、安全=实心三角、远离=空心三角；AIS 矢量线危险更粗实线、注意细虚线；靠泊关键点圆危险 / 注意 / 正常三档大小；目标列表与靠泊仪表加图标 + 文字（危险 / 注意 / 安全 / 远离）
- 风 / 气压预报模式可选（ECMWF IFS 默认，另有 ECMWF AIFS、GFS、ICON、CMA GRAPES）
- 浪 / 海流改用 Copernicus Marine 全球分析预报（浪 VHM0/VMDR，海流 utotal/vtotal 含潮流与波浪漂流），经新加坡服务器 `ocean-relay` 中转（账号只存服务器）；中转不可用时自动回退 Open-Meteo Marine 并在天气面板提示。服务端代码见 `server/ocean-relay/`
- 天气图层（地图右侧云图标）：风（箭头 + kn）、气压（hPa 数值，不画等压线）、浪（浪高 + 浪向）、海流（流向 + kn），4×5 格点读数，可选预报时刻（现在 + 0–72 h）；数据来自 Open-Meteo 预报与 Marine 公共接口，面板显示各来源更新状态
- 航线天气与 ETA：对激活航线取 8 个采样点，按当前 SOG（≥ 1 kn）或计划航速推算到达时刻并取该时刻的风 / 浪 / 压 / 流，大风大浪标橙
- 航线：反转航线、指定下一航路点、清除（取消激活）、到达圈半径、终点到达告警、计划航速、目标到达时刻与所需航速、本船轨迹（关 / 1 / 6 / 24 h，海图上画线）
- 对水航速：解析 VHW，海图读数新增 STW；ROT 声音（设置页，右转高音 / 左转低音，转得越快越密）
- 航行 / 靠泊模式按钮改为「方向盘·航行」与「橙底船·靠泊」，图标加文字，一眼可分
- 潮汐页新增「官方 485 站」：经国家海洋信息中心潮汐网页接口查询当日逐时潮高与高低潮（未认证最多前后 7 天；无书面条款，经用户确认使用；网页接口无文档，可能随时变动，失败时回退同名离线站或过期缓存）
- 潮汐页新增「手动潮汐表」：抄录纸质潮汐表高低潮，相邻点半周期余弦插值、两端按日周期外推（近似，不含增减水）
- 潮高曲线支持长按后拖动读取任意时刻潮高（15 分钟吸附 + 触感反馈）；三种来源共用同一曲线 / 乘潮窗口 / UKC 逻辑
- 潮汐页移植 weather-briefing 的潮汐板块：任意日期查询（测站当地日）、农历 / 月相 / 巨·大·中·小潮汛提示与对照说明、全天潮高曲线上的乘潮窗口（UKC ≥ 要求值，需已核对水深基准）
- Open Waters 的 Seamap 与 Seascape 改为两个独立开关，可同时打开（至少保留一个）
- MapTiler 底图 8 项可选（Streets / Ocean / Satellite / Satellite with labels / Topo / Basic / Vector / Custom），密钥存 Keychain，点「保存」生效；未用真实密钥实测
- 「海图图层」页顶部新增底图选择（离线 / OpenFreeMap / Open Waters），不必再进设置页
- 内置底图样式新增 Open Waters Seamap（CC BY 4.0）与 Seascape（ODbL，水深）；设置页与署名栏常驻「不得用于航行」警告
- 在线目录新增 MapTiler 卫星影像（需自备密钥，条款未核对）
- 新增 App 图标（深海军蓝科技底 + 发光罗盘环 + 带厚度的金属感船体 + 靠泊线与距离标注），生成脚本 `scripts/gen_icon.swift`
- 版权署名「© 2026 jamieyeoh. 保留所有权利。」写入「关于」页、Info.plist（NSHumanReadableCopyright）、README 与 THIRD_PARTY_NOTICES；「关于 / 隐私」补写天气取数会发送的内容（视野内格点经纬度与时刻）

### Changed
- 主屏底部的署名条与免责声明条：打开软件时显示 3 秒后自动收起（0.9.14 起；初为 8 秒，0.9.15 改 3 秒；署名内容变化——开关天气 / 换底图——时署名条再显示 3 秒）；完整署名随时可在「关于」页与地图左下角 ⓘ 查看

- 显示模式改为 白天 / 夜晚 / 红光 / 自动（随系统深浅色：深色用夜晚、浅色用白天），原「黄昏」并入「夜晚」；旧设置自动迁移（白天→白天，黄昏→夜晚，夜间→红光，未设过→自动）
- 海图图层页去掉所有右侧开关：底图用左侧单选圆圈（互斥），叠加层用左侧勾选圆圈（可多选），整行可点；自定义源的「作为底图」开关移入「编辑」表单（Open Waters 的 Seamap / Seascape 子选项开关保留）
- 底图统一互斥：离线 / OpenFreeMap / Open Waters / MapTiler / OSM / 天地图影像 / 自定义底图只能选一个，选了其中一个其余自动关闭；注记、航标、水深、NOAA 海图、MBTiles 等叠加层不互斥，可任意叠加。原先开目录里的 OSM 会盖住上方的底图切换，现已解决
- 设置页的「底图样式」并入「海图图层」页（只保留一处）；自定义源可选「作为底图 / 叠加层」，关闭自定义源不再把它删掉
- 环境缓存上限默认值由 50 MB 改为 500 MB（只影响从未手动改过该项的安装；浏览过的瓦片自动缓存，不做批量预取）
- 夜晚 / 红光模式：改为窗口级调光层（正片叠底），底图（含 Open Waters 等在线矢量底图）、控件、标签栏、弹出页一起压暗；夜晚去蓝，红光只留红色通道；设置页新增「夜间亮度」滑块（0.15–1，默认 0.45）

### Fixed
- 审核 v0.9.18 全量修复（0.9.19，73 项中修 S0 全部 / S1 绝大部分 / S2 择要，详见 `docs/review/2026-12-08-v0.9.18-full-audit.md`）：
  - **告警不再失效静默**：靠泊告警由 `BerthMonitor` 脱离视图 10 Hz 驱动；数据丢失单独告警（不再当「正常」复位）；复位迟滞 3 s；走锚有声音 + 触觉 + 确认；进后台 / 锁屏发本地通知「后台不监视」；回放时靠泊声音静音。
  - **无效不再画成安全**：本船位置过期 / 目标运动未知 / 目标位置 > 180 s → 「未评估」图标与列表，不再画成「远离」；缺 SOG / COG 不再补 0；系泊判定须 SOG < 1 kn；本船位置过期时船点变灰并停止跟随；艏向上模式艏向丢失时保持朝向并提示；EBL / 图幅门禁只用新鲜位置。
  - **算法**：LocalFrame 跨 180° 经线；GGA / RMC / GLL 定位质量白名单；NMEA 与 AIS 经纬度 / 艏向范围检查；AIS 多片组装加信道、超时、上限；UKC 下沉量不再截顶并用 STW、NaN 不当安全、未录入水深 / 吃水不算 UKC；VelocityFilter 缺 COG 不伪造；TrackRecorder 拒非有限坐标。
  - **S-57 / 导入**：ISO 8211 `A(w)` 宽度校验与强制前进、RCNM 校验、属性过滤 nan / inf、坐标展开总预算、GeoJSON 序列化前校验；海图导入 / 重建串行、重建中断隔离标记防崩溃循环、拒绝版次降级、读盘解压移出主线程并限体积；RTZ `radius` 须有限且 > 0；航线库保存失败提示。
  - **安全与发布**：ocean-relay 未设令牌默认拒绝（`RELAY_ALLOW_ANON=1` 才放行）、`/health` 不暴露登录态；主动 AIS 查询 `$ECAIQ` 默认关闭、首次连接询问；演示船只绑回环；`build_ipa.sh` 版本必填并注入包内（此前 IPA 内版本停在 0.9.16）；`check.sh` 去重复测试。
  - 地图：attach / detach 配对（iPad 分栏不再翻倍节拍）、跟随单一状态源、`{key}` percent-encode、瓦片边界。
- 文档：HANDOFF 改写为当前快照；`navi-ios-build` 技能路径改 `build/DD-sim`；SPEC §1 与实现一致；调和潮汐历元注释更正。

- S0：回放结束后日志时基数据被当作新鲜（负时龄）——融合拒绝未来时间戳，回放停止清空管线。
- S1：回放时 Extra 源混入；录制主线程 fsync；断线后录制丢失；STS 泊位线无时龄/低速 COG 门禁；S-57 共线抽稀误差累积；无本船位置时提泊位线水域点随机。
- S2：录制文件名冲突覆盖、写盘失败 UI 不同步、停船估算异常加速度。详见 `docs/review/2026-12-08-v0.9.17-code-review.md`。

- 修复 `HDM` 磁航向混入真艏向融合（FMEA #5）及 `HDG` 复用陈旧磁差，新增 `ZDA` 墙钟偏差 > 10 s 时停用 VDO 秒戳扣减。
- 修复跨源位置/速度天线刚体转动速度未折算问题（`ShipKinematics.translateVelocity`）。
- 拆分 `LogRecorder`（20 MB 分卷、30 天自动清理、导出前敏感信息确认）与 `ReplayEngine`（严格使用日志物理时钟保证 `1×/2×/4×/10×` 倍速物理保真与暂停/Seek），消除主线程 100 Hz `@Observable` 刷新抖动。
- 官方 485 站潮汐移除客户端直连 NMDIS 网页抓取（仅走自有中转 + 本地缓存 + 37 港调和回退），`ukcDatumSignature` 切港/切源/切图幅自动复位且未更新图幅禁算 UKC。

- 文档：SPEC §1 / HANDOFF / 审核交接清单改为「单一天线参考点、固定优先级自动选源」，删去与实现不符的「分源天线换算」「逐量手动选源」，补适用边界与时钟偏差风险（审 P09）
- 审核剩余 S1（P09–P16 部分）：系泊抑制接入泊位线距离（原为死代码）；低音量横幅改 KVO 实时刷新、音频被打断结束后重新激活会话；终端 ROT 零偏校核要求 ROT 窗口也覆盖、高频样本折算有效样本量；Kalman 方差防负、噪声须为正；S-57 UCS-2 双字节终止符、SG2D/SG3D 多字段、SOUNDG 多指针、多外环内洞按包含关系归属；天气图层开启时主屏常显 Open-Meteo / Copernicus 署名，关于页补署名与隐私披露（在线底图瓦片、官方潮汐外发）
- 天气竞态与靠泊页（审 P07/P08/P24）：视野取消不再误判为中转故障去回退 Open-Meteo；用代际号防旧任务清掉新任务的 busy / inflight；先到的风压不再清掉已上图的浪 / 海流；视野跨 180° 经线可取数；静止视野每 30 分钟自动刷新；空航线不再强解崩溃；靠泊告警更新移出 `View.body`；仅端线越线 / 危险时也显示横幅与静音键；点选端线不再冒充主 SIDE 线；文本建泊位线少于两行不再越界崩溃
- 不可信输入防护（审 P11/P12）：ZIP 拒绝声明大小与压缩数据不成比例的伪造条目（防数十字节 ZIP 预分配数百 MB）、EOCD 注释长度须延伸到文件尾；ISO 8211 格式串嵌套重复总项数上限 2 万；瓦片拦截器校验 z/x/y 范围并去掉 `request.url!` 强解；GPX / RTZ 全文件查 DTD / 实体声明并拒绝 UTF-16；新增 5 个恶意样本回归测试
- 依 Gemini 审核（0.9.5，处置见 `docs/review/GEMINI_REVIEW_TRIAGE_0.9.5.md`）：主屏读数 / CPA 对过期数据显示「过期」并停止外推；泊位线端点外距离不再跳变、纵向速度与绘线方向无关；Open-Meteo Marine 海流不再重复换算（低报 46%）；过期 ROT 不再阻断 Kalman 回退 / 误标终端级；VDO 自动锁定本船 MMSI；截断的 GPX / RTZ 不再静默导入；UDP 预设自动切 UDP；后台超时回调改主线程；红光 / 夜晚下红、橙底横幅改黑字；主屏 fps 仅调试版显示；中转服务加请求跨度 / 时间片上限（未部署）
- 红光配色对齐 weather-briefing「驾驶台夜航红光」：本船 / 强调色改 D94848、危险 EE4444，不再用满亮纯红（日间 / 夜晚两档对照后保持：日间高对比海蓝，夜晚刻意去蓝而不用其天蓝强调色）
- 红光模式太刺眼：参考 weather-briefing「驾驶台夜航红光」（暗底 + 低峰值柔和红，无满亮纯红），把红光调光层峰值压低（默认亮度下红通道约 0.82 → 0.39，滑块范围不变）；状态栏时间为系统独立窗口，无法染色
- 红光模式下实心按钮（连接 / 确认为本船 / 保存）红字落在红底上看不见：改描边样式；靠泊「危险！点此确认静音」按钮夜间改黑字

- 天气图层：风 / 气压与浪 / 海流改为并行取数、谁先到谁先上图（原先要等海流中转全部返回，慢网络下一直显示「待获取」）；取数中的视野小幅移动不再作废请求；格点吸附到 0.05° 以命中服务器缓存；状态行取数中显示「获取中…」；中转超时 60 s
- Copernicus 中转：补装 scipy（插值必需），每个时间片只下载一次再内存插值（20 点网格 58 s → 19 s）；App 中转请求超时 45 s → 90 s
- 自定义瓦片源添加后无法编辑、点一下就被删除：行内的「删除」按钮没设按钮样式，在列表里让整行都成了删除按钮。现改为明确的「编辑」「删除」按钮，删除前二次确认；编辑可修改名称、地址、级别、投影、底图 / 叠加类型（MBTiles 不可编辑地址）
- Open Waters Seamap 看不到航标：样式里 24 个航标图层（灯、浮标、灯桩、顶标、岩石、沉船、地标等）的过滤器用了按级别抽稀的 `["zoom"]`，MapLibre Native 7.1.0 不支持，整层被丢弃；另外 `sprite` 写成两张图集的数组，Native 只取第一张。现把样式在本机补丁后再加载（按级别段拆层、改单图集、`icon-overlap` 转旧版布尔），在旧金山湾模拟器验证灯塔、灯光扇区、浮标、锚地图标均出现
- 官方 485 站在国内网络直连不通：现先走自家新加坡中转（与气象导航 App 同一服务，只发送港口代码与日期），不通再官方直连（3 次重试 + 半截响应校验），最后用缓存；中转只有离线推算时不当成官方数据

### Removed
- 在线目录里的 `maptiler-sat` 栅格条目（由 MapTiler 底图取代）

## [0.8.1] - 2026-12-06

### Added
- 设置页「试听告警声」：连响 3 声并显示发声结果与当前音量，用于上船前验证音量 / 静音键 / 中断
- 泊位线坐标输入兼容全角逗号、分号、全角空格（中文输入法下不再报「第 1 行无效」）

### Changed
- 靠泊模式下收起首屏免责声明卡，避免靠泊面板过高把读数顶出屏幕（「关于」页仍可查看）
- 后台断线 / 重连横幅（FMEA #7）：后台宽限到期断线后回前台，显示红色「正在重连，读数勿使用」，收到新数据后转绿色「已重连」并 6 秒后消失
- 数据链路延迟：每源固定延迟（设置页）、VDO UTC 秒戳估时龄、乱序旧数据保护（FMEA #6）

## [0.8.0] - 2026-12-06
- M2：碰撞几何与 CPA/TCPA 分级、AIS 目标库与系泊抑制、解析圆弧预测；海图本船/AIS 图层、AIS 目标页、昼暮夜主题（夜间全红）、单位设置、演示 +200 船；Natural Earth 离线底图（全球 50m + 中国周边 10m）；M3：瓦片 URL 模板展开（{z}{x}{y}{-y}{s}{q}{key}{bbox}）、HTTPS / GCJ-02 域名守卫、3395/3857 数学、内置目录（OSM、NOAA、天地图）、图层管理页与测试按钮、署名常显、密钥进 Keychain、自定义 User-Agent。

### Added
- M8：关于 / 免责声明页、前后台生命周期（后台宽限、回前台重连、常亮屏）、靠泊页低音量横幅、SPEC FMEA 验收记录
- M7 S-57：ISO 8211 解析与 S-57 装配（拒绝清单、拓扑拼环、GeoJSON）、ZIP 读取器（也用于 ZIP 封装的 RTZ/GPX）、电子海图管理页（导入 / 启停 / 安全水深）、S-52 风格分层渲染（深度分区、等深线、安全等深线、水深标注、危险圈）、超比例尺与「未更新」提示；离线底图字形（Noto Sans）
- M6 航线潮汐：GPX/RTZ 导入、激活航线 XTE/DTG/ETA 与告警、航线图层；37 港调和潮汐（与原引擎一致）、高低潮、UKC 估算（基准须核对）
- M5 引航终端：终端健康面板、校验和激增告警、源间位置 / 艏向交叉校验、ROT 零偏校核（四项收敛条件）与「终端级」判据、本船自动识别、GST 解码、专有语句厂商提示
- M4 余项：「本船」尺寸设置、END 线距离/速度评估、危险级告警声音与确认静音
- M4 靠泊：泊位线（固定水域侧、SIDE/END）、关键点距离与接近速度/夹角/σ、分级告警、轮廓预测、泊位库与 GPX 导出、10 Hz 靠泊仪表（AIS 级标注「未经实测标定」）
- M3：ArcGIS MapServer 切片方案自动配置、WMS GetMap 模板生成、环境缓存上限与清除；NOAA / OpenFreeMap 条款核对写入准入表
- M3 矢量样式切换：离线 / OpenFreeMap 三种在线样式，切换后重装自有图层，失败自动退回离线
- M3 MBTiles 导入：`MBTiles` 只读读取（含单测）、文件库、图层页导入入口，经拦截层离线显示
- M3 重投影：`Reproject`（3395 / ArcGIS 4326 → 3857 双线性重采样，纯 Swift，含单测）与 `TileInterceptor`（URLProtocol 拦截 MapLibre 瓦片请求）；DEBUG 启动参数 `-tileLayersJSON` 注入图层
- M1 数据链路：NMEA/AIS 解码（gpsd 黄金样本通过）、卡尔曼艏向/ROT、本船融合、TCP/UDP 传输、记录与回放、`navi-emitter` 场景发生器、App「数据源」页
- 初始化跨端项目契约 v1（创建端：claude-code）
- M0 骨架：NaviCore / S57Kit 两个 Swift 包、XcodeGen 工程、MapLibre 7.1.0 空壳（本地 style.json）、`build_ipa.sh` 无签名打包与自检、SPEC 初稿（含 FMEA）、`navi-ios-build` Runbook 技能
