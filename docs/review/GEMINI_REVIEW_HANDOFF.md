# 领航助手（Navi-Copilot）交叉审核交接清单 —— 交给 Gemini

> 版本 0.9.5（build 26）｜截至 2026-12-07｜提交 HEAD 以 `git log -1` 为准｜作者：jamieyeoh｜© 2026 jamieyeoh. 保留所有权利。
> 本文自包含：不读仓库也能理解全貌；要核对细节时按 §3 的顺序读文件。
> 本包**不含**任何密钥、账号、令牌、服务器登录信息。仓库里 `App/Sources/Services/WeatherService.swift` 的 `defaultRelay` 含一个自有中转服务的公开 URL；若不愿外传，送审前先把它换成占位符。

---

## 0. 给 Gemini 的开场提示词（可直接粘贴）

> 你是独立技术评审，不是作者。请先读本文 §1–§9，再按 §3 顺序读代码，最后只做一件事：**挑问题**。范围：遗漏、风险、错误、过度设计、与声明不符之处。不要重写方案，不要新增功能，不要夸奖，不要复述优点。每条问题按 §10 的格式写。拿不出可核对来源的外部知识一律标【待核实】，不得编造标准条款号、规格参数、网址或文献。数学与逻辑结论必须先写出独立推导再下结论。

## 1. 项目一页纸

| 项 | 内容 |
| :--- | :--- |
| 是什么 | 净室自研的 iOS 引航 / 辅助靠泊 App「领航助手」：接船上 AIS 引航插头（WiFi 透传 NMEA 0183 / VDO / VDM）与引航终端，显示本船态势、AIS 目标与 CPA 告警、靠泊仪表（关键点到泊位线的距离与接近速度）、在线 / 离线海图、S-57、航线与潮汐 / UKC、天气图层 |
| 为谁 | 作者本人及引航员用的**辅助参考工具**；非型式认可设备，不替代 ECDIS、雷达与正规瞭望 |
| 交付物 | 无签名 IPA（`build/NaviCopilot-0.9.5.ipa`），作者自行企业证书重签；无 App Store、无账号体系、无订阅 |
| 规模 | App 壳约 4,700 行 Swift；`NaviCore` 约 3,600 行；`S57Kit` 约 600 行；测试约 3,100 行；中转服务 Python 约 230 行 |
| 测试 | NaviCore 163 个 Swift Testing 用例 / 43 套件；S57Kit 11 个 / 4 套件；中转服务 13 个 pytest（均通过） |
| 技术栈 | Swift；iOS 部署目标 27.0；SwiftUI + MapLibre Native 7.1.0；XcodeGen；两个 SPM 包（Swift 6）+ App 壳（Swift 5 模式 + 完整并发检查告警） |
| 用户设备 | iPhone 15 Pro Max（iOS 27.0.1）；iPad Pro 11 寸一代（仅 WiFi、无蜂窝）；企业证书重签（无 7 天限制） |
| 插头事实（用户确认） | 拟用 KSN11-WB / CP3-BW：**无独立 ROT、有 GNSS、WiFi + 蓝牙**。靠泊精度只能到「AIS 级」，终端级与零偏校核降为 v1.1 |

## 2. 合规与红线（审核时请按此判断「越界」）

1. **净室**：不做 FairPlay 解密、不碰 S-63 / SENC、不复用竞品代码 / 资源 / 私有格式 / 服务；竞品分析笔记在仓库外。实现依据公开标准（IEC 61162-1、ITU-R M.1371、IHO S-57、IEC 61174 RTZ、GPX 1.1、OGC）。
2. **密钥**：任何密钥只走 Keychain / 服务器环境；禁止进仓库、日志、配置。仓库有 pre-commit 钩子扫描。
3. **提交纪律**：禁 `--no-verify`；每个提交带 `Agent:` trailer；未推送远端、未打 tag（无 git remote）。
4. **在线数据条款**：逐源建表见 `docs/spec/TILE_SOURCES.md`；天地图无官方条款依据、NMDIS 485 站官方潮汐接口**无书面授权**（作者知情后决定使用，见 §8 风险 R7）。
5. **隐私**：不收集个人数据、无账号、无统计；开启天气图层时只向 Open-Meteo 与自建中转发送视野内格点经纬度与时刻（关于页已如实写明）。

## 3. 仓库地图与建议阅读顺序

```
AGENTS.md            项目契约与「项目经验」（§7 含大量实测踩坑）
HANDOFF.md           进行中状态（四栏）
CHANGELOG.md         [Unreleased] 记录 0.8.x–0.9.x 全部变更
docs/PLAN.md         原始方案 + 2026-12-06 首轮 Gemini 审核处置记录（26 条）
docs/spec/SPEC.md    公式、参数理由、FMEA（§4）与验收记录（§6）
docs/spec/TILE_SOURCES.md   在线源准入表
Packages/NaviCore/   纯逻辑：NMEA/AIS 解析、融合、靠泊、CPA、航线、潮汐、重投影、MBTiles、ZIP、终端健康、模拟器
Packages/S57Kit/     ISO 8211 / S-57 解析与 GeoJSON 输出
App/Sources/         SwiftUI 界面、MapLibre 控制器、服务层
server/ocean-relay/  Copernicus Marine 中转服务（FastAPI，部署在作者自建服务器）
scripts/             setup / check / build_ipa / release / gen_icon
```

**推荐阅读顺序（风险高 → 低）**：
1. `Packages/NaviCore/Sources/NaviCore/Berthing/`（`BerthLine.swift`、`Berthing.swift`）+ `SPEC.md` §核心算法对照 —— 靠泊运动学与符号约定
2. `OwnShip/OwnShipFusion.swift`、`HeadingKalman.swift`、`Terminal/RotBiasCheck.swift` —— 融合、新鲜度、零偏校核
3. `NaviCore/.../Zip/ZipReader.swift`、`Packages/S57Kit/Sources/S57Kit/ISO8211` 与 `S57`（解析与装配）—— 不可信输入
4. `App/Sources/Map/TileInterceptor.swift` + `NaviCore/.../Tiles/`（重投影、MBTiles、模板展开） —— 3395 / 4326 重投影与瓦片拦截
5. `App/Sources/Services/WeatherService.swift`、`server/ocean-relay/app.py` —— 并发、缓存、中转服务暴露面
6. `App/Sources/Theme/ThemeVeil.swift`、`AppTheme.swift` —— 本轮新增的夜间调光层
7. `App/Sources/Services/ConnectionModel.swift`、`BerthAlarm.swift`、`App/Sources/App/ContentView.swift` —— 生命周期、告警

## 4. 架构与数据流

```
TCP/UDP/回放/演示 → LineFramer(CR/LF、$/! 黏连拆分) → 校验和 → 解码(标准语句 + AIS 多片组包)
  → OwnShipFusion(逐量按固定优先级自动选源〔无手动入口〕、单一天线参考点〔不做分源换算，见 SPEC §1〕、按源类型新鲜度、无效不填充、源延迟、VDO 秒戳估时龄)
  → 靠泊 / CPA / 航线 / 预测 / 潮汐 → @Observable 模型（UI 节流）
  → MapController 按图层节流写 MLNShapeSource（靠泊模式本船 10 Hz，其余 2 Hz；AIS 2 Hz）
```
- 10 Hz 本船与靠泊数据不经 SwiftUI 观察；靠泊仪表自行按帧读最新快照。
- 外部数据：Open-Meteo（风 / 气压，默认 ECMWF IFS）；浪 / 海流优先走自建中转 → Copernicus Marine（merged-uv 表层海流含潮流，VHM0/VMDR 浪），失败回退 Open-Meteo Marine；官方潮汐优先走自建中转（NMDIS），失败回退离线调和推算（App 必须识别并拒收中转的「推算」冒充）。
- 瓦片：Web Mercator 直连；3395 与 ArcGIS 4326 经自定义 `URLProtocol`（主机 `reproj.navi.invalid`）拦截后重采样；MBTiles 经同一拦截层。

## 5. 里程碑与版本时间线

| 里程碑 | 状态 |
| :--- | :--- |
| M0 骨架 / M1 数据链路 / M2 态势主屏 / M3 在线海图 / M4 靠泊 / M5 引航终端 / M6 航线潮汐 / M7 S-57 | 已完成 |
| M8 发布收尾 | 代码与文档完成；`release.sh --version 1.0.0` dry-run 通过；**作者决定「先不发布」**，未打 tag |
| M1.5 真机实录标定 | **未做**（需上船录 2–3 段真实靠泊数据）；所有阈值仍是未标定默认值 |

近期版本：0.8.9 底图互斥 / 叠加层 + Open Waters 航标修复 → 0.8.10–0.8.12 自定义源编辑、图层页重做、显示模式四选 → 0.9.0 对照 CaptMate 补功能（天气图层、沿线天气、航线扩展、轨迹、STW、ROT 声音）→ 0.9.1 预报模式 + Copernicus 中转 → 0.9.2 中转提速与补依赖 → 0.9.3 天气并行取数 → 0.9.4 夜晚 / 红光调光层、图标、版权署名 → **0.9.5 告警冗余编码（形状 / 线型 / 文字）**。

## 6. 验证状态矩阵（审核时请重点质疑「已验证」的覆盖面）

**A. 单测 / 对照验证过（离线可复现：`scripts/check.sh`）**
- NMEA 校验与拆分、GGA/RMC/VTG/HDT/ROT/THS/GST/VHW 解码；AIS 报文 1/2/3/5/18/24/27 对 gpsd 黄金样本逐字段一致
- 靠泊运动学：固定水域侧、越线 d<0 不翻转、反向绘制不变、±127 停用预测、解析圆弧对照小步积分
- CPA/TCPA 分级、系泊抑制只降级不隐藏
- 潮汐：37 港调和合成与 weather-briefing 原引擎 20 个黄金值逐一相等
- S-57：三份 NOAA 样例要素数 = DSSI 声明；与 GDAL `ogr2ogr` 按对象类对照（要素数相同；DEPARE/LNDARE/DEPCNT/COALNE/SOUNDG 几何相对差 0）。**只对照了这 5 个类**
- ZIP / ISO 8211 fuzz（各 2000–3000 轮）；3395 重投影 45°N 偏移 49.43 px 对 EPSG 公开参考值

**B. 模拟器验证（iPad 13 寸 / iPhone 17）**：主屏、数据源、靠泊四种状态截图、海图图层页、天气页、夜晚 / 红光调光、图标显示、Open Waters + 天气、Copernicus 中转端到端（新加坡海峡 / 长江口数值合理）

**C. 真机验证（iPhone 15 Pro Max，作者本人）**：后台 10 s / 25 s 不断线、超过 25 s 回前台自动重连；试听告警与碰线告警声正常；渲染帧率「一直 60」（用户口述，无分项记录）。**0.8.3 之后的版本多数未在真机复测**（含 0.9.3 天气并行取数、0.9.4 调光层与图标）

**D. 完全未验证 / 【待核实】**
- 真实设备（KSN11-WB / CP3-BW）的地址、端口、语句集、输出率、是否输出 VDO 本船类型 5、专有语句字段、单客户端占用行为
- 真实 ROT 与零偏量级；M1.5 实录；精度分级与告警阈值（`limit(d)=clamp(0.10+0.004·d, 0.10, 0.50) m/s` 等）均未标定
- 静音键 / 来电中断下的告警行为（用户仅回「一切正常」）
- 真实 ArcGIS 服务、真实 WMS 服务、真实第三方 MBTiles、文件选择器导入流程（模拟器无法点选择器，用播种容器替代）
- MapTiler 真实密钥下的 8 项样式；天地图 `tk` 与条款
- 3395 与 3857 同瓦片网格范围的假设；4326 原点假设
- Open-Meteo 商用 / 署名条款细则；Copernicus 账号配额、对终端用户经中转再分发的条款
- 红光 / 夜晚调光层在真机上的实际亮度与可读性

## 7. 本轮（0.9.3–0.9.4）新增内容的设计要点，请重点审

### 7.1 夜晚 / 红光「窗口级调光层」（`ThemeVeil.swift`）
- 做法：在 key window 最上层加一个不拦截触摸的 `UIView`，`layer.compositingFilter = "multiplyBlendMode"`，`zPosition = 1_000_000`。夜晚 = 乘 `(l, 0.95l, 0.82l)`（去蓝压暗）；红光 = 乘 `(min(1,1.5l+0.15), 0, 0)`（只留红色通道）；`l` 为设置页「夜间亮度」（0.15–1，默认 0.45）。
- 原因：在线矢量底图（Open Waters / OpenFreeMap / MapTiler）有自己的配色，原先只对离线底图和栅格叠加层调色，夜间会很亮；系统控件与弹出页也是亮灰白。
- **请质疑**：
  1. 红光是**单色**，危险 / 注意 / 安全三级告警颜色（红 / 琥珀 / 绿）在红光下无法靠颜色区分 —— 是否仅靠形状、文字、闪烁足够？是否违反「颜色不得作为唯一信息通道」的可访问性与航海人机原则？
  2. 状态栏在独立窗口，不受调光；系统 alert / 菜单 / 键盘是否被覆盖未逐一验证。
  3. `multiplyBlendMode` 在 Metal 图层 / `MTKView` 上的行为跨设备一致性【待核实】；低亮度下 OLED 近黑区域与暗适应的真实效果需真机。
  4. 红光默认亮度 `0.15+1.5×0.45 ≈ 0.83` 是凭模拟器截图定的，未经驾驶台实测。
  5. 全屏正片叠底层的 GPU 成本（高频靠泊模式 10 Hz + 200 AIS）未测。

### 7.2 天气并行取数（`WeatherService.swift`）
- 风 / 气压与浪 / 海流用 `withTaskGroup` 并行，谁先到谁先上图；取数中视野小幅移动（中心位移 <25% 跨度、跨度变化 ±25%）不作废；格点吸附到 0.05° 以命中服务器缓存；中转超时 60 s。
- 动机：用户真机上「风 / 气压不显示、浪 / 海流一直待获取」；服务端实测正常，原因是顺序取数 + 移动即作废。**真机是否已解决：未复测。**
- **请质疑**：`withTaskGroup` 内调用 `@MainActor` 的 `self.sample`，取消语义与 `busy/inflight` 状态机是否存在竞态（例如 `refreshSoon` 取消后 `inflight` 清理、`similar()` 判定后漏刷新）；视野停在「相似」范围内但时间已过一小时是否仍会刷新。

### 7.3 Copernicus 中转服务（`server/ocean-relay/`）
- FastAPI + `copernicusmarine`，监听回环，经反向代理对公网暴露 `GET /api/v1/ocean/points?lat=&lon=&t=`；参数 ≤40 点、时间 −1 天…+6 天、30 分钟 TTL 缓存、60 次/分钟**全局**滑动窗口限速（不区分来源）、串行取数锁、内存上限 1200 MB（systemd）。
- **请质疑**：接口**无鉴权**，任何人可调用并消耗作者的 Copernicus 账号配额与服务器出站流量；限速是**全局**的，意味着任何人刷满 60 次/分钟即可让真实用户一直拿到 429（可用性被拒绝服务），是否应按来源 / 共享密钥区分？缓存键含精确坐标，能否被构造请求打爆？错误信息是否泄露内部路径？是否应加共享密钥 / 应用校验？

### 7.4 图标与版权
- 图标由 `scripts/gen_icon.swift` 用 CoreGraphics 生成（可复现）；版权署名「© 2026 jamieyeoh. 保留所有权利。」写入关于页、`NSHumanReadableCopyright`、README、THIRD_PARTY_NOTICES。**未选择开源许可证**（保留所有权利）；若将来要开源或分发，需要作者另行决定。

## 8. 已知风险与缺口清单（作者自己已知，请判断严重度并补漏）

| ID | 内容 | 现状 |
| :--- | :--- | :--- |
| R1 | 靠泊精度取决于 ROT；纯插头只能「AIS 级」，VDO 约 10 s 一次、艏向 1° 量化 | 已在界面标「AIS 级 · 未经实测标定」；需 M1.5 实录 |
| R2 | 告警阈值、新鲜度门槛、精度分级、系泊抑制判据均为默认值 | 未标定 |
| R3 | 红光单色下告警分级的可辨识性（见 §7.1） | 0.9.5 已补形状 / 线型 / 文字冗余编码（模拟器验证），真机未测，待审 |
| R4 | `.001+` S-57 更新文件不应用；多图幅仅按用途等级叠层未用 M_COVR 裁剪；无灯标 / 浮标符号 | 已在界面标注；未更新图幅禁止算 UKC，但当前 UKC 由手输水深，无调用点 |
| R5 | OpenFreeMap 港区离线包未做（MapLibre 公共 API 无法限并发，无法满足 ≤4 并发） | 归 v1.1 |
| R6 | ◇ 已裁剪项：Wheel-over 线、物标点选、SLCONS/BERTHS→泊位线、安装位置标定、航向偏置、ArcGIS/WMS 真实服务验证 | 归 v1.1 |
| R7 | NMDIS 485 站潮汐接口为非公开网页接口，**无书面授权依据**；作者知情后选择使用，经自建中转降低直连风险 | 合规风险：请评估 |
| R8 | Open-Meteo 非商业免费条款与署名细则 | 【待核实】 |
| R9 | 中转服务无鉴权（见 §7.3） | **待审** |
| R10 | 仅 5 个 S-57 对象类做了 GDAL 几何对照 | 其余类仅要素数 |
| R11 | 帧率「一直 60」为口述，且是 MapLibre 渲染帧率，不含 SwiftUI 仪表卡顿 | 证据弱 |
| R12 | 版本 0.8.3 之后多数功能未在真机复测 | 需作者安装 0.9.5 复测 |
| R13 | 模拟器首次点「连接」偶尔停在「连接中」十余秒，原因未查 | 未定位 |
| R14 | 天气图标网格在高密度视野下有重叠（风 / 气压 / 浪 / 流同点叠放） | 视觉问题，未处理 |

## 9. 构建与复现（只读审核可跳过）

```bash
scripts/setup.sh                       # 需联网；幂等；启用 .githooks
scripts/check.sh                       # 离线：两包 swift test + App 模拟器构建 + 契约体检
scripts/build_ipa.sh 0.9.5             # 版本号是位置参数；产出 build/NaviCopilot-0.9.5.ipa
swift scripts/gen_icon.swift out.png   # 重新生成图标
cd server/ocean-relay && python -m pytest tests   # 中转服务单测（需 venv）
```
模拟器验收用 DEBUG 启动参数：`-themeChoice night|red|day|auto`、`-baseStyle openWaters`、`-debugCamera "lat,lon,zoom"`、`-tileLayersJSON '<JSON>'`（Bool 型参数在 UserDefaults 参数域里是字符串，不能直接当 Bool 用，见 AGENTS.md §7）。

## 10. 审核重点问题（请逐条回应；也欢迎补充）

1. **靠泊数学**：对照 `SPEC.md` 与 `Berthing/`，独立推导 `u_P = u − r·y_P`、`v_P = v + r·x_P`、船体系→ENU 转换、固定法线的有符号距离与接近速度符号；检查泊位线端点外取最近点的处理、反向绘制不变性、`d<0` 时的告警语义。
2. **融合与新鲜度**：VDO 低频（10 s 量级）+ 插头 GNSS（位置 / SOG / COG）+ 艏向 Kalman 的组合，在「AIS 级」下有哪些会误导引航员的最坏情形？灰显 / 降级是否足够？
3. **红光单色告警可辨识性**（§7.1）与夜晚调光层的实现缺陷。
4. **并发与状态机**（§7.2）：`WeatherModel` / `ConnectionModel` / `MapController` 的主线程写 `MLNShapeSource`、`Task` 取消、`@Observable` 在 10 Hz 下的开销。
5. **不可信输入**：ZIP、ISO 8211、GPX / RTZ（含 XXE / DOCTYPE 拒绝）、MBTiles（SQL 参数化）、瓦片拦截层的 URL 解析；有无整数溢出、越界、拒绝服务路径。
6. **中转服务暴露面**（§7.3）与成本滥用；`defaultRelay` 写死在 App 里的取舍。
7. **隐私声明与实际行为是否一致**：关于页「不收集、不上传个人数据」与天气 / 潮汐 / 瓦片请求带出的位置信息；`User-Agent` 内容；日志与记录文件含 MMSI 与船位的保留与分享提示。
8. **合规**：R7（NMDIS）、R8（Open-Meteo）、Copernicus 经自建中转再分发、Open Waters「不得用于航行」声明与本 App「预报 · 不可用于导航」措辞是否充分；MapLibre / Noto Sans / GDAL 码表 / Natural Earth 等许可义务是否全部满足（见 `THIRD_PARTY_NOTICES.md`）。
9. **过度设计 / 可删项**：本轮已含 40+ 个可配置项，哪些对「引航员在驾驶台上使用」没有价值或会增加误操作风险？
10. **测试缺口**：除 §6-D 外，哪些高风险路径只有「自洽」测试而没有独立依据（例如模拟器与解码器共用编码器）？

## 11. 输出格式（请严格照此）

**§1 总判断**（≤5 行，只写最大的三个风险）

**§2 问题清单**（按严重度排序，最多 30 条）

| ID | 级别 | 类别 | 位置（文件:行 或 章节） | 问题（≤2 句） | 依据（证据编号 / 外部来源 / 【待核实】） | 影响 | 建议方向（≤1 句，不得展开成方案） | 把握度 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |

- 级别：S0 阻断（安全 / 不可行 / 违规）、S1 高、S2 中、S3 低。
- 类别：遗漏 / 风险 / 错误 / 过度设计 / 不可验证 / 合规 / 自相矛盾。
- 把握度：高 / 中 / 低；外部知识没有可核对来源的一律不得标「高」。

**§3 独立核算**：对应 §10 第 1 条的推导步骤与结论，写明与代码 / SPEC 是否一致。

**§4 对 §8 风险表的回应**：逐条写「同意 / 部分同意 / 不同意」并一句话理由；新增风险请追加 R15+。

**§5 发布前必须先做的事项**（≤3 条）。

## 12. 审核禁区

- 不要建议对竞品做解密或绕过（FairPlay、S-63、SENC、授权校验一律不碰）。
- 不要读取、索取或猜测任何密钥、账号、服务器登录信息；本项目不提供。
- 不要把「已知风险表」里作者已承认的项当成新发现重复提出；若认为严重度被低估，请指出具体理由。
- 审核结果回来后，由作者与 Claude 逐条分类为「采纳 / 驳回 / 待验证」，只改被采纳的条目，不会整篇重写。
