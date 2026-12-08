# S-52 表达规格（P0 取证记录）

> 状态：P0（2026-12-08）。本文件只记**已在原文或实测中确认**的事实；其余一律标【待核实】，不凭印象写规则或色值。
> 版权：IHO S-52 文档禁止未经许可复制、再分发。本文件只做转述与条款号索引，**不摘抄原文**；原始 PDF 存放在仓库外（`~/Developer/_research/iho-s52/`），不入库。
> 净室例外（2026-12-08，用户决定）：**先用 OpenCPN `chartsymbols.xml` 作为颜色表与查找表来源**，见第 7 节。这偏离了「净室自研」的原约定，GPL 后果与限制见第 7 节。

## 1. 已取得的原文与缺口

| 文件 | 页数 | SHA256 | 内容 |
| :--- | :-: | :--- | :--- |
| `S-52 PresLib Ed 4.0.3 Part I Addendum_Clean.pdf` | 564 | `9a494ff1…2da68d` | PresLib 4.0.3 符号库（符号几何、颜色令牌、`Called by CSP` 调用关系）。**不含**颜色表数值与查找表 |
| `S-52 Edition 6.1.1 - June 2015.pdf` | 70 | `66fa7301…b96536` | S-52 主文本（显示基础/标准、颜色须以 CIE xy + 亮度 L 给出等） |
| `S-52_App1_ed4.0.0_Apr12.pdf` | 8 | `a0fa6720…5864e` | 附录 1：ENC 更新指南（版权声明；P1 更新器的正文依据，待精读） |

**仍缺（P2 起编码前必须补齐）**：
1. PresLib Appendix A 的三张颜色表（Day / Dusk / Night，CIE xyL 数值，或其机器可读 `.dai`）；
2. Appendix B–F 的符号化查找表（点 / 线 / 面 / 纸质 / 简化，含显示类别、显示优先级、视图组列）；
3. 条件符号化程序（CSP）的流程文字：`SEABED`、`DEPCNT`、`DEPVAL`、`UDWHAZ`、`SNDFRM`、`OBSTRN`、`WRECKS`、`LIGHTS`、`RESARE`、`OVERSC` 等。

IHO 公开页面（`/en/enc-portrayal`、`/s-52-portrayal-bulletins`、`/s-52-faq-s`，页面标注 2021-01-14 最后修改）没有给出 4.0.x 的下载链接，文档区需登录；上述三项须由用户从 IHO 文档区或其他合法渠道取得后放入 `~/Developer/_research/iho-s52/`。

## 2. v3 方案 P0 七项核实清单的结论

| # | 事项 | 结论 |
| :-: | :--- | :--- |
| 1 | 4.0.3 包结构与 `.dai` | 提供的 PDF 内没有 `.dai`；4.0.3 是否仍附 `.dai`【待核实】 |
| 2 | 调色板名称与 CIE→sRGB | S-52 6.1.1 确认颜色以 CIE xy 色度坐标 + 亮度 L 规定，并有 Day / Dusk / Night 三张表；调色板精确标识与数值**未取得**，是否直接给 sRGB 参考值【待核实】 |
| 3 | `SNDG1` / `SNDG2` | 符号 `SOUNDG00…` 等水深数字符号只用 `SNDG1`；`SAFCON01` 等深线数值符号用 `DEPDW` + `SNDG2`。「按安全水深选哪一个」属于 `SNDFRM04` 流程，原文未取得【待核实】；v2 的写法与我的印象都不能当定论 |
| 4 | CSP 名称与版次 | 4.0.3 符号部分中**确认出现**：`SNDFRM04`、`SAFCON01`、`TOPMAR01`、`RESARE04`（v3 写的 `RESARE03` 有误）、`RESCSP02`、`OBSTRN07`、`WRECKS05`、`UDWHAZ05`、`LIGHTS06`（v3 写的 `LIGHTS05/06` 应为 06）、`SLCONS04`。**未出现**：`SEABED01`、`DEPCNT03`、`DEPVAL02`、`OVERSC01`（名称来自评审印象，仍【待核实】） |
| 5 | `CATOBS` 各枚举分支 | 本地 `s57attributes.csv` 里 CATOBS 只有属性名、无枚举值；枚举含义须以 S-57 Appendix A 或 GDAL `s57expectedinput.csv` 为准【待核实】；各值是否触发孤立危险物属 `OBSTRN07` 流程【待核实】 |
| 6 | Display Base / Standard / Other 映射 | 须从查找表显示类别列与 IMO MSC.232(82) / MSC.530(106) 核定【待核实】 |
| 7 | Esri 导出参数、S-64 | Esri 参数已实测（见第 3 节）；S-64 测试集可获取性与许可【待核实】 |

## 3. NOAA ENC Online（Esri Maritime Chart Service）参数字典（2026-12-08 实测）

- 服务：`https://gis.charttools.noaa.gov/arcgis/rest/services/MCS/ENCOnline/MapServer/exts/MaritimeChartService/MapServer`（版本 10.9；能力 `Map,Query`；图像格式 PNG / PDF；服务自述「Not to be used for navigation」）。
- 参数接口：`…/MapServer/parameters?f=json&full=true`（`ECDISParameters` 版本 10.9.1）。**没有名为 `display_params` 的键**，参数分散为 `DynamicParameters.Parameter` 与 `ParameterGroup`。
- 对照时必须锁定的键（`name`：默认值 / 取值）：

| 键 | 默认 | 取值或说明 |
| :--- | :-: | :--- |
| `SafetyContour` | 30.0 | 米 |
| `SafetyDepth` | 30.0 | 米 |
| `ShallowContour` | 2.0 | 米 |
| `DeepContour` | 30.0 | 米 |
| `TwoDepthShades` | 2 | 1=False（四色），2=True（两色）。描述为「用两色还是四色显示水深面」 |
| `ColorScheme` | 0 | 0=DAY，4=DUSK，5=NIGHT |
| `AreaSymbolizationType` | 1 | 1=Plain，2=Symbolized |
| `PointSymbolizationType` | 2 | 1=Simplified，2=Paper chart |
| `DisplayCategory` | `1,2,4` | 1=DISPLAYBASE，2=STANDARD，4=OTHER |
| `IntendedUsage` | `0` | 0=全部，1 Overview … 5 Harbour，6 Berthing |
| `HonorScamin` | 2 | 1=False，2=True |
| `IsolatedDangers` / `IsolatedDangersOff` / `DisplaySafeSoundings` / `DisplayLightSectors` / `LabelContours` / `LabelSafetyContours` / `TextHalo` 等 | 见 JSON | 1=False，2=True（`TextHalo` 在返回中 1=On、2=Off，方向相反，截图前以实际 JSON 为准） |
| `DisplayDepthUnits` | 1 | 1=米，2=英尺，3=英寻 |

- 图层 0–12（如 11「Shallow water pattern」、12「Overscale warning」默认关闭）。
- 注意：该服务的「标准参数」是每次请求的显示设置；**本机与它并排对照时，两边必须取同一组值**。

## 4. NOAA 目录与测试图幅（2026-12-08 实测）

- 目录 `https://charts.noaa.gov/ENCs/ENCProdCat_19115.xml`：约 52 MB（SHA256 `bfe6cdb2…92373f`），7245 条记录；每条含图名、`alternateTitle`（海域名）、版次（形如 `46.1`，小数点后为 UPDN）、等效比例尺分母、下载链接；**没有边界框字段**，按海域名检索。
- **重要发现：现有样例 `US5CA13M` 已不在 2026-12-08 的目录里**（被取代或取消的原因【待核实】）。`US5MA22M` / `US5MA1AM` 本次未逐一核对。
- 新增跨使用带 + 含更新文件的旧金山湾测试集（均来自上述目录，原始 zip 与 `CATALOG.031` 保存在 `~/Developer/_research/noaa-enc/`）：

| 图幅 | 使用带 | 海域 | 含更新文件 |
| :--- | :-: | :--- | :--- |
| US3CA1GF | 3 | San Francisco Bay | 否（仅 .000） |
| US4CA2BK | 4 | Oakland Harbor to Redwood City | .001 |
| US4CA2CK | 4 | Richmond Harbor to Carquinez Strait | .001 .002 |
| US5CA16M | 5 | SF Bay 南部 | .001 |
| US5OAKEI | 5 | Alameda / Oakland Inner Harbor | 否 |
| US5OAKFF | 5 | Golden Gate / Marin | .001 .002 .003 |
| US5OAKFG | 5 | Alcatraz / Angel Island | .001 .002 |
| US5OAKFH | 5 | Treasure Island | .001 |

  SHA256 见 `docs/testdata/README.md`。注意这些图幅是否彼此重叠、能否构成 `INTU 3→4→5` 的真实重叠样本，要在 P1 用 M_COVR 实测确认。
- `US5MA22M.000` 仅 5,614 字节、几乎无要素：保留为「极小图幅边界单测」，**不作视觉基准**。

## 5. NOAA 基准截图规程（四要素锁定）

1. **版次同日锁定**：抓在线基准图的同一天下载图幅，记录每幅 `(DSNM, EDTN, UPDN, ISDT)` 与 UTC 截图时间。
2. **船员参数锁定**：按第 3 节字典，把在线请求与本机设置设为同一组（`SafetyContour`、`SafetyDepth`、`ShallowContour`、`DeepContour`、`TwoDepthShades`、`ColorScheme`、`DisplayCategory`、`PointSymbolizationType`、`AreaSymbolizationType`、`HonorScamin`）。
3. **比例尺与视口锁定**：`iPhone 17` 与 `iPad Pro 13-inch (M5)` 模拟器，固定 `-debugCamera "lat,lon,zoom"`，对齐 `ChartStore.displayScale` 与服务端导出的 `bbox/size`。
4. **6 类视口**：跨带交界、无 `DEPCNT` 的疏浚港池（`DRGARE`）、干出滩与跨 0 m 面、孤立暗礁/沉船/障碍物、扇区灯与浮标立标、限制区与分道通航制。具体坐标待 P1 解析出图幅范围后选定。

## 7. OpenCPN `chartsymbols.xml`（用户 2026-12-08 决定先用）

- 来源：`https://raw.githubusercontent.com/OpenCPN/OpenCPN/refs/heads/master/data/s57data/chartsymbols.xml`；2,239,641 字节、49,325 行；SHA256 `66d2dffa…4007b7`；存仓库外 `~/Developer/_research/opencpn/`。
- 内容（已实测）：7 张颜色表（`DAY_BRIGHT`、`DAY_BLACKBACK`、`DAY_WHITEBACK`、`DUSK`、`NIGHT`、`DAY_HICON`、`NIGHT_HICON`，**直接给 sRGB**，不是 CIE）；3,057 条查找表（含对象类型、显示优先级、显示类别、符号化指令串如 `AP(...);LS(...)`）；线型、图案、符号定义。
- 解决了第 1 节缺口的两项：颜色表（P0 清单第 2 项，调色板标识为 `DAY_BRIGHT` / `DUSK` / `NIGHT`）与查找表。**仍缺**：CSP 流程文字（`SEABED`、`DEPCNT`、`SNDFRM`、`UDWHAZ` 等的判定分支）——OpenCPN 把这些写在 C++ 里，不在此文件，仍须以 IHO 原文为准。
- 旁证：该表中 `SNDG2` = (7,7,7) 近黑、`SNDG1` = (125,137,140) 灰，与「SNDG2 用于需要醒目的浅水数字、SNDG1 为弱化灰」的印象一致；但按安全水深选哪个仍属 `SNDFRM04`【待核实】。
- 水深色：`DEPIT`(131,178,149) `DEPVS`(115,182,239) `DEPMS`(152,197,242) `DEPMD`(186,213,225) `DEPDW`(212,234,238)（`DAY_BRIGHT`）。这些是 OpenCPN 的值，**未与 IHO CIE 表核对**。
- **许可后果（须知）**：OpenCPN 以 GPL 发布【该文件所在目录的具体许可条款未单独核实】。基于它生成的色表、查找表代码或数据属于衍生作品。个人自用且不分发 IPA 时通常不触发 GPL 的分发义务；**一旦把 IPA 或源码交给他人，必须先换成 IHO 原文自行派生的数据，或按 GPL 开放对应源码**。因此：
  1. 该文件**不入库**；仓库内只放由它生成的、带来源标注的派生产物，并在文件头注明「源自 OpenCPN chartsymbols.xml（GPL）」，便于日后整体替换；
  2. 生成脚本集中在 `scripts/`（尚未写），换源时只改这一处；
  3. `AGENTS.md` 目标里的「净室自研」表述现已与此冲突，是否改写由用户决定。

## 8. OpenCPN 条件符号（CSP）逻辑摘录（2026-12-08，用户决定；仅转述，不入库源码）
- 来源：OpenCPN `libs/s52plib/src/s52cnsy.cpp`（GPL），原文存仓库外 `~/Developer/_research/opencpn/`，SHA256 `d094d9345fa76acf601ca2c1a48da7d65f06f3086b8f810e6d1ab9f8a5014ea4`。
- **版本警告**：OpenCPN 实现的是 PresLib 3.x 时代版本（DEPCNT02 / SNDFRM02 / OBSTRN04 / WRECKS02），**不是 4.0.3**（SNDFRM04 / UDWHAZ05 / OBSTRN07 / WRECKS05）。下列规则只作 P2/P3 草案，与 4.0.3 符号 PDF 冲突处一律【待核实】。
- **SEABED01 / DEPVAL01 / UDWHAZ03 在 OpenCPN 里的真实状态**：SEABED01 为空桩；DEPVAL01（`DEPVAL01` 入口）报「无条件符号」，仅内部 `_DEPVAL01` 恒返回未知（取下伏 DEPARE 最浅 DRVAL1 的逻辑被注释掉）；`_UDWHAZ03` 有实现。水深面着色逻辑实际在 DEPARE01（见 §7 与此前摘要）。
- **DEPCNT02（等深线）**：
  1. 面状 DEPARE 的边线：DRVAL1 ≤ 安全等深线 ≤ DRVAL2（DRVAL2 缺省取 DRVAL1）→ 安全线；否则若 DRVAL1 等于数据里「下一个更深的等深线」→ 也算安全线。
  2. DEPCNT：VALDCO 等于安全等深线，或等于「下一个更深等深线」（容差 1e-4）→ 安全线。
  3. QUAPOS 非 0 且在 [2,10) → 虚线（安全线：DASH 宽 2 色 DEPSC；普通：DASH 宽 1 色 DEPCN）；否则实线（SOLD 宽 2 DEPSC / 宽 1 DEPCN）。
  4. 安全线升为 DISPLAYBASE，且取消 SCAMIN 限制。
  5. 「下一个更深等深线」由图幅上下文预计算（OpenCPN 在载入时扫描），我们应在 `S57Dataset` 阶段 2 对每个使用带计算。
- **UDWHAZ03（孤立危险物）**，被 OBSTRN04 / WRECKS02 调用：
  1. 水深值缺失：EXPSOU≠1 → 直接危险。
  2. 水深值已知且 ≤ 安全等深线（或 EXPSOU=1）→ 取与该物标相交的 DEPARE/DRGARE：线状且 DRVAL2 < 安全等深线 → 危险；面状且 DRVAL1 ≥ 安全等深线（且 EXPSOU≠1）→ 危险。
  3. 危险且 WATLEV 为 1 或 2（干出 / 水上）→ 不画孤立危险符号；否则出符号 ISODGR51，并升为 DISPLAYBASE。
  4. 与我先前对 Gemini 的批评一致：比较用的是**安全等深线**，不是安全水深；真正 4.0.3 的 UDWHAZ05 差异【待核实】。
- **SNDFRM02（水深点）**：
  1. 取值 >40000 视为 99999，<-1000 视为 0；比较前加 ±0.01 修正舍入；前缀 SOUNDS（≤ 安全水深）否则 SOUNDG。
  2. TECSOU 含 6（扫海）→ 加 `B1` 符号；QUASOU 含 3/4/5/8/9 或 STATUS 含 18，或 QUAPOS 在 [2,10) → 加 `C2`（低可靠性圈）。
  3. |值|<10：个位符号 `1d`，小数符号 `5d`（小数 0 不画），负值加 `A1`；10~30.99 且有小数：十位 `2d`（≥10）+ 个位 `1d` + 小数 `5d`；其余整数：<100 为 `1d`+`0d`（负值为 `2d`+`1d`+`A1`），<1000 为 `2d`+`1d`+`0d`，<10000 为 `2d`+`1d`+`0d`+`4d`，更大再加 `3d` 前缀。
  4. 英尺 / 英寻显示的换算与取整分支存在，我们只用米，可忽略。
  5. 上列符号名 `SOUNDx..` 是 S-52 符号库约定，需与 4.0.3 符号 PDF 核对后才能定稿【待核实】。
- 缺口：OBSTRN04 / WRECKS02 的其余分支（按水深分档选符号、扫海线、WATLEV 组合）尚未逐条整理，P3 前补读。

## 9. IHO 官方 S-101 表达目录中的 CSP 逻辑（2026-12-08，用户提供仓库）
- 来源：IHO 官方仓库 `iho-ohi/S-101_Portrayal-Catalogue`（main），`PortrayalCatalog/Rules/*.lua`。仓库**无 LICENSE 文件**（API 返回 404），版权条款【待核实】，故只转述、原文存仓库外 `~/Developer/_research/iho-s101pc/rules/`，不入库。SHA256 前 12 位：SEABED01 `0fe204c6157b`、DEPCNT03 `9a56eae48b3a`、SNDFRM04 `6d8b04683d9a`、UDWHAZ05 `be2d6f86615b`、DEPVAL02 `5138069bbff0`、DEPARE03 `03d93811d34f`、OBSTRN07 `287714089d33`、WRECKS05 `fea041d1ade9`。
- **性质**：这是 **S-101** 的 Lua 移植，沿用 S-52 PresLib 4.0.x 的 CSP 名称与流程（含 SEABED01、DEPCNT03、SNDFRM04、UDWHAZ05、OBSTRN07、WRECKS05），不是 S-52 原文。属性名换成 S-101 命名（`depthRangeMinimumValue`≈DRVAL1、`valueOfSounding`≈VALSOU、`waterLevelEffect`≈WATLEV 等）；代码注释里多处引用「S-52 PL 3.4 / 4.0.1 / 4.0.3」并指出差异。因此它比 OpenCPN（3.x）更接近 4.0.3，但仍须与 4.0.3 符号 PDF 抽查，冲突处【待核实】。
- **SEABED01（水深面着色）**：令 d1=最小深度、d2=最大深度（可缺）。
  - 两色模式：d1≥0 且（d2 缺或 d2>0）→ DEPVS；d1≥安全等深线且（d2 缺或 d2>安全等深线）→ DEPDW。默认 DEPIT（干出）。
  - 四色模式：依次在 0→DEPVS、浅水等深线→DEPMS、安全等深线→DEPMD、深水等深线→DEPDW 逐级覆盖。
  - 「浅」= 未达安全等深线：叠 DIAMOND1 图案（S-52 10.5.7），再恢复面的默认显示分组 13030 / 优先级 3；同时发安全等深线告警引用。
  - 这给出了 4.0.x 的色名：四色为 DEPVS/DEPMS/DEPMD/DEPDW，干出为 DEPIT（此前 v3 方案写的 `DEPSH` 确实不存在，已核实）。
- **DEPARE03（深度面边线 → 隐式安全等深线）**：对每条边查共享它的要素。若本面 d1 < 安全等深线 → unsafe，否则 safe；若共享 DepthContour 且其 VALDCO 等于安全等深线 → 直接 loc_safety；否则看共享的 DepthArea / DredgedArea 的 d1 同法归类；否则（共享陆地 / 未测区 / 船坞 / 闸室）再看是否同时满足「有陆地或未测区」「不是内陆水体」「线性构筑物 WATLEV 为 1、2、6 或缺省」，满足则 unsafe（代码注释说明：采用 PL 3.4 判法，因 4.0.1 在安全水域邻陆地时权重不对）。**边满足 `loc_safety` 或同时 unsafe 且 safe 时画安全等深线**：显示分组 13010、优先级 24，QUAPOS（质量值）不是 1/10/11 时用虚线，否则实线，线宽 0.64、色 DEPSC，共享 DepthContour 时再沿线贴 VALDCO 标注。
  - 工程含义：安全等深线 = 面与面共享边上「一侧浅于、另一侧不浅于」安全等深线的边，不依赖 DEPCNT 要素存在。
- **DEPCNT03（等深线）**：按边拆分，边的位置质量 ∈{非 1/10/11} → 虚线，否则实线，线宽 0.32、色 DEPCN；标注用 SAFCON01（水深数字，沿线中点）。**S-101 版里没有「下一个更深等深线」升格逻辑**（OpenCPN 的 DEPCNT02 有），安全等深线完全由 DEPARE03 决定。
- **UDWHAZ05（孤立危险物）**：仅当 DEPTH_VALUE ≤ 安全等深线时才考虑，并发危险告警引用。
  - 周围水深（`surroundingDepth`，由 DEPVAL02 / 所在面推出）缺失或 ≥ 安全等深线 → 危险：WATLEV 为 1/2（干出 / 水上）→ 分组 14050、优先级 24，**不出符号**；否则分组 14010、优先级 24、尺寸上限无限（SCAMIN 无穷），返回符号 ISODGR01。
  - 否则若开启「浅水危险」选项且 0 ≤ 周围水深 < 安全等深线 → 同上但分组改 24050（干出）/ 24020（出 ISODGR01）。
  - 对照 OpenCPN：用安全等深线（非安全水深）、WATLEV 1/2 不画符号两点一致；S-101 版多了「周围水深」与「浅水危险」选项，且 `surroundingDepth` 的取法在代码里标了 TODO（目前取较深那个面，应取最浅面）。
- **DEPVAL02**：先取周围水深；没有 → 无值。有的话仅当 WATLEV=3（总是淹没）且 `expositionOfSounding`（对应 EXPSOU，枚举含义【待核实】）为 1 或 3 时 LEAST_DEPTH 取周围水深，否则 LEAST_DEPTH 置空；SEABED_DEPTH 始终等于周围水深。同样标有「应改取最浅面」TODO。
- **OBSTRN07 / WRECKS05（要点）**：
  - 取深度：`VALSOU` 否则默认净空深度；都没有且 WATLEV∈{3,4,5} 或缺省时走 DEPVAL02；仍无 → 类别值 6（S-101 `categoryOfObstruction`，具体含义【待核实】）或 WATLEV=3 取 10.0；WATLEV=5 取 0；否则取 −15.0。沉船另有：CATWRK=1（非危险沉船）取 20.1 或「海底深度 − 6.6」中较大者（≥20.1 时）；WATLEV 3/5 取 0；否则 −15.0。
  - 先调 UDWHAZ05；点要素有危险符号则只出它；无危险符号时：VALSOU ≤ 安全水深 → DANGER01（含水深数字，干出礁等有分支）；> 安全水深 → DANGER02（带水深数字）；无 VALSOU 时按 WATLEV / CATOBS / CATWRK 在 OBSTRN01/03/11、UWTROC03/04、WRECKS01/04/05 之间选符号。
  - 线要素：QUAPOS ∈[2,9] → LOWACC31（危险时 LOWACC41）；否则 危险或无水深或 ≤ 安全水深 → 点线 CHBLK，其余虚线 **CHGRD**（代码注释说 PL 4.0.3 OBSTRN07 此处颜色与面不一致，提请 ENCWG，已改）；面要素：危险 → DEPVS + FOULAR01 + 点线；有水深 → 点线 / 虚线 + 水深数字；无水深按 WATLEV 填 CHBRN（干出）、DEPIT（WATLEV=4）、DEPVS（其余）。
  - 以上符号名（DANGER01/02/03、UWTROC03/04、OBSTRN01/03/11、WRECKS01/04/05、ISODGR01、LOWACC31/41、FOULAR01）与 4.0.3 符号 PDF 的核对状态：WRECKS05 等在 S-101 符号目录出现，其余需对 `preslib403.txt` 抽查【待核实】。
- **SNDFRM04（水深点符号）**：
  - 前缀：值 ≤ 安全水深 → `SOUNDS`、色 SNDG2、低精度圈 `C3`；否则 `SOUNDG`、SNDG1、`C2`。**这里与 OpenCPN 3.x 不同**：旧版两种前缀都用 `C2`。
  - 扫海（TECSOU 含 4 或 18，S-101 编码）→ 加 `B1`；低精度：要素为无底深度、或 QUASOU∈{3,4,5,8,9}、或 STATUS 含 18 → 加低精度圈；否则位置质量非 1/10/11 → 也加。
  - 数字拆分（符号名 = 前缀 + 位码 + 数字）：负号：|值|>9.9 且有小数 → `A3`，>9.9 无小数 → `A2`，否则 `A1`；<10：`1d`（+ 有小数则 `5d`）；10~30.9 且有小数：`2d`、`1d`、`5d`，偏移 1.6；<100：`1d`、`0d`；<1000：`2d`、`1d`、`0d`，偏移 1.6；<10000：`2d`、`1d`、`0d`、`4d`；更大：`3d`、`2d`、`1d`、`0d`、`4d`，偏移 1.6。
  - 注意：S-101 的位码约定（首位 `1/2/3` 代表位权，`0/4/5` 代表末位、千位、小数）与 OpenCPN 一致；小数用 1 位截取而非四舍五入。**用 `ScaledDecimal`（整数 + 小数位数）处理，不用浮点**，对应我们的「水深整数 / 小数拆分」结论。
- 与 OpenCPN 的冲突清单（以 S-101 / 4.0.x 为准）：①SNDFRM 低精度圈浅水 C3；②无「下一个更深等深线」升格；③UDWHAZ 多「周围水深」与浅水危险选项；④安全等深线由面共享边判定。以上仍属 S-101 移植，**不是 S-52 4.0.3 原文**，P2/P3 实现前用符号目录与 NOAA ENC Online 实测抽查。

- **差异兜底（用户 2026-12-08 决定）**：S-101 与 S-52 4.0.x 的视觉与核心安全规则视为高度一致；S-57 旧属性映射带来的少量差异，用 App 内置的 NOAA ENC Online（Esri 原生 S-52 渲染）按 §5 四要素锁定、同视口并排核对来校准，不再等 4.0.3 CSP 原文。限定：并排只能校准**该视口里出现的**要素与分支（如视口内无 WATLEV=4 的沉船，对应分支就没被验证），故测试视口须覆盖 §4 测试集的干出、危险物、等深线、低精度等分支，未覆盖的分支仍标【待核实】。

## 6. 阻塞与下一步

- **P2 起编码的剩余阻塞**：CSP 流程文字（颜色表与查找表已由 §7 暂时解决）。
- P1（Dataset 两段式重构、更新器、按使用带拼图）可以先开始，不依赖 PresLib 数值，依据是 S-57 Ed 3.1 §8 与 S-52 附录 1。
- v3 的 P1 建议拆为 P1a（两段式重构 + 更新器，附「重构前后输出要素逐项一致」黄金回归）与 P1b（按使用带合并、遮罩、`M_COVR` 门禁、`ChartStore` 保存更新文件）；低带要素的防吞字处理要覆盖点、面标注与沿线文字，不止 `PRIM == 1`。
