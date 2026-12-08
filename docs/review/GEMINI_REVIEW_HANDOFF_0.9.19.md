# 领航助手（Navi-Copilot）交叉审核交接清单 —— 交给 Gemini（0.9.19）

> 版本 0.9.19（build 39）｜基线 `main@0b419a4` 之上 4 批本地提交（以 `git log` 为准）｜截至 2026-12-08｜作者：jamieyeoh
> 本文自包含；要核对细节时按 §4 顺序读文件。本包**不含**任何密钥、账号、令牌、服务器登录信息。

## 0. 开场提示词（可直接粘贴）
> 你是独立技术评审，不是作者。请先读本文 §0–§8，再按 §4 顺序读代码，只做一件事：**挑问题**。优先复核 §5「本轮已修」是否真修对、有无引入新缺陷；其次找遗漏。不要重写方案、不要新增功能、不要夸奖。§6 里标「未修 / 待核实」且给了理由的项不要当新发现重复提出（认为严重度被低估或理由不成立的除外，须写具体依据）。拿不出可核对来源的外部知识一律标【待核实】，不得编造标准条款号、规格参数、网址或文献。数学与逻辑结论必须先写独立推导再下结论。每条问题按 §8 的格式写。

## 1. 项目一页纸
| 项 | 内容 |
| :--- | :--- |
| 是什么 | 净室自研 iOS 引航 / 辅助靠泊 App：接 AIS 引航插头（WiFi / BLE 透传 NMEA 0183、VDO / VDM），显示本船态势、AIS 目标与 CPA 告警、靠泊仪表、在线 / 离线海图与 S-57、航线、潮汐 / UKC、天气图层、录制与回放 |
| 定位 | 引航员**辅助参考工具**，非型式认可设备，不替代 ECDIS、雷达与瞭望 |
| 技术栈 | Swift（iOS 27）、SwiftUI、MapLibre Native 7.1.0、XcodeGen；SPM 包 `NaviCore`（纯逻辑，Swift 6）、`S57Kit`（S-57 解析，Swift 6）；App 壳 Swift 5 模式；服务端 `server/ocean-relay`（Python FastAPI，Copernicus 中转） |
| 交付 | 无签名 IPA，作者自行重签；无账号体系 |
| 测试 | NaviCore 247 项、S57Kit 25 项；App 壳**无测试 target**（已知缺口） |

## 2. 红线（评审时不得建议违反）
- 不得读 / 提交 `.env*`、密钥；不得 `--no-verify`；提交须带 `Agent:` trailer。
- 无效数据必须显示为「未评估 / 数据丢失 / 过期」，**不得**画成「安全 / 远离 / 正常」。
- `HDM` 不进真艏向融合；`HDG` 仅在本句自带有效磁差时换算；`ZDA` 与本机 UTC 偏差 > 10 s 停用 VDO 秒戳扣减；跨源速度须 `ShipKinematics.translateVelocity` 折算；回放必须用 `RecordLine.monotonic` 物理时钟。
- 未应用 `.001+` 更新的图幅禁算 UKC；中转返回 `offline_harmonic` 一律拒收。
- 后台决策：**不加 `audio` 后台保活**；进后台只发本地通知。主动 AIS 查询默认关闭。
- 所有阈值均为未经实录标定的起点，不要把它们当「已验证事实」。

## 3. 数据流（一图读懂）
`TCP / UDP / BLE / 回放 → LineFramer → NMEA / AIS 解码（NaviCore） → OwnShipFusion（按新鲜度选源） + AISTargetStore（目标库 / CPA） → ConnectionModel（App 层枢纽，约 930 行）→ mapFrame() 10 Hz → MapController 各图层（OwnShipLayer / AISMapLayer / NavToolsLayer / S57MapLayer）` ；靠泊告警：`BerthMonitor`（10 Hz Task）→ `BerthEvaluator.evaluate` → `BerthAlarm`（声音 / 触觉 / 横幅状态）。

## 4. 阅读顺序
1. `AGENTS.md`（§7 项目经验）、`docs/spec/SPEC.md`、`docs/review/2026-12-08-v0.9.18-full-audit.md`（73 项逐条状态）。
2. 告警链：`App/Sources/Services/BerthMonitor.swift`、`BerthAlarm.swift`、`Features/BerthGaugeView.swift`、`App/AppCoordinator.swift`、`App/ContentView.swift`（锚更与横幅）。
3. 无效数据显示：`Packages/NaviCore/Sources/NaviCore/Targets/AISTargetStore.swift`（`motion(at:)`、`RiskAssessor.assess(now:)`）、`Services/ConnectionModel.swift` `mapFrame`、`Map/AISMapLayer.swift`、`Map/OwnShipLayer.swift`、`Map/MapController.swift`。
4. 解码与算法：`NMEA/StandardSentences.swift`、`AIS/AISAssembler.swift`、`AIS/AISMessage.swift`、`Collision/Geometry.swift`、`Tide/UKC.swift`、`OwnShip/VelocityFilter.swift`、`Route/AnchorWatch.swift`。
5. 不可信输入：`Packages/S57Kit/Sources/S57Kit/ISO8211/ISO8211.swift`、`S57/Dataset.swift`、`S57/GeoJSON.swift`、`App/Sources/Services/ChartStore.swift`、`Route/Route.swift`。
6. 安全与发布：`server/ocean-relay/app.py`、`scripts/build_ipa.sh`、`scripts/check.sh`、`App/project.yml`。
7. 测试：`Packages/NaviCore/Tests/NaviCoreTests/AuditFix0918Tests.swift`、`Packages/S57Kit/Tests/S57KitTests/ISO8211Tests.swift`（`MaliciousS57Tests`）。

## 5. 本轮已修：请逐项复核（重点找「修错 / 修漏 / 引入新问题」）
| 编号 | 修法要点 | 请重点核对 |
| :--- | :--- | :--- |
| N-53/54/59 | `BerthMonitor` 脱离视图 10 Hz 驱动；输入失效走 `dataLost` 通道（不复位确认）；低于危险线持续 3 s 才复位 | `dataLost` 触发 / 解除条件是否会误报或漏报；确认（acknowledge）与复位交互；Task 生命周期（`start/stop`）是否泄漏 |
| N-01 | 锚更须新鲜位置 + 新鲜艏向 + 已知尺寸；走锚有声 + 触觉 + 确认；半径可调 | 抛锚点推算（艏向 + `toBow`）几何；默认半径「船长 + 80 m」依据是否合理（经验起点） |
| N-57/15 | 进后台发本地通知；过期回调同步结束后台任务 | `MainActor.assumeIsolated` 在后台任务过期回调中是否安全；通知权限请求时机 |
| N-35/36/37/55/62 | 缺 SOG / COG → 未评估；`motion(at:)` 外推，> 180 s 未评估；系泊须 SOG < 1 kn；`tri-unknown` 图标；列表「未评估」；「仅风险」过滤不隐藏未评估 | 外推公式；180 s 阈值是否过松 / 过紧（AIS 报告间隔随航速变化【待核实 M.1371 表】）；排序对 nil 的比较是否稳定 |
| N-56/61/63/64/58 | 位置过期船点变灰并停止跟随；艏向丢失保持朝向；跟随单一状态源；EBL / 图幅门禁用新鲜位置；attach/detach 配对 | `detach` 后 `mapView=nil` 与 SwiftUI 重建顺序（新 attach 先于旧 dismantle）是否有竞态；`detach(ifCurrent:)` 正确性 |
| N-38/39/42/43/44 | `LocalFrame` Δlon 归一；GGA / RMC / GLL 质量白名单；经纬度 / 艏向范围；磁差方向 | 白名单是否过严（如 GGA 质量 6 估算、RMC 模式 E）；是否误拒真实插头语句 |
| N-45 | AIS 分片 key 含信道、10 s TTL、上限 | 超时依据；同序号交错场景 |
| N-40/51/60 | UKC 不再截顶，STW 优先，NaN / 未录入 → 不可用 | 12 kn 提示阈值依据【待核实】；STW 缺失时回落 SOG 是否合理 |
| N-41/49 | 缺 COG 不伪造；TrackRecorder 拒非有限坐标 | 滤波首帧行为 |
| N-02/03/04/05/06/28 | ISO 8211 宽度 / 前进 / 项数；RCNM 范围；nan 过滤；`isValidJSONObject`；坐标预算 12 M | 预算对真实大图幅是否过小（NOAA 样例远低于）；`.text(nil)` 末尾放行是否仍可被放大 |
| N-07/08/09/11 | `ChartStore` 串行；`.rebuilding` marker 隔离；拒绝降级；后台读盘解压并限体积；签名含版次 | marker 在「重建成功但进程在删 marker 前被杀」时的误隔离；串行 gate 的 Task 链是否可能死等；临时目录清理 |
| N-10 | RTZ radius 须有限且 > 0；航线库保存失败提示 | `note` 覆盖逻辑 |
| N-13/25 | 中转 fail-closed、`/health` 去登录态、依赖上界 | 503 / 401 路径与限流顺序；是否有绕过（`X-Forwarded-For` 取最后一段的信任模型） |
| N-14 | 主动查询默认关，首连询问，回环免询问 | 询问弹窗是否可能反复弹出；未决定时的出站通道 `outStream` 保留是否有副作用 |
| N-12/30 | `build_ipa.sh` 版本必填 + 注入 + `plutil` 自检；`check.sh` 单次测试 | 脚本在版本含非数字时的行为；注入变量是否真的覆盖 `project.yml` 值（**未实际出包验证**） |
| N-16/17/18/22/24/26/71 | 切源清快照；回放不改 `sourceName`；profile 1 s 缓存；演示船仅回环；瓦片边界；`{key}` 编码；回放静音 | 缓存键是否漏项导致手改尺寸不生效；演示船仅回环后 App 内置连接是否仍可用【未实机验证】 |

## 6. 未修 / 待核实清单（不要当新发现）
- 未修 S2：N-20（回放全量载入内存、formatter 每行新建、导入无上限）、N-21（UDP 不过滤来源）、N-27（MBTiles defensive / wal-shm）、N-29（TrackLog 解码失败保护、导入日志改名后可被清理）、N-47、N-50、N-52、N-65–69、N-70（等距圈 / 尺寸范围）、N-72、N-74（CPA 无声音告警，设计缺口）。部分修：N-19、N-24（Task 线程回调）、N-62（仅 180 s 一档）、N-11。
- 待核实：N-46（AIS 24B 辅助船尺寸位含义，M.1371-5）；N-68（栅格底图是否盖住 S-57）；N-09 / N-58 的实机效果；MapLibre 缓存是否明文保存带 `tk=` 的 URL；线上 `RELAY_TOKEN` 是否已设；真实插头是否输出 AIS 类型 5 / 24；后台 / BLE 真机行为。
- 未做验证：模拟器交互验收、真机、ocean-relay pytest（本机无 pytest）、实际出包。

## 7. 架构重构建议（下一阶段，请评估而非照做）
1. `NavPipeline` 下沉 NaviCore：把 `ConnectionModel` 里的帧化 → 解码 → 融合 → 目标库 → 评估收成纯逻辑，App 只做传输与 UI；使告警评估可在 `swift test` 里回归。
2. 增加 App 测试 target（至少 `BerthEvaluator`、`BerthAlarm` 状态机、`ChartStore` 串行 / 隔离）。
3. 回放改流式解析（现全量载入）。
4. CPA 声音 / 触觉告警的设计（现只靠图标颜色与形状）。

## 8. 问题报告格式
```
#N｜严重度 S0/S1/S2/S3｜类别（正确性/安全/并发/性能/可维护）
位置：文件:行
问题：一句话
失效场景：输入/状态 → 错误输出（须具体可复现）
依据：代码行 / 独立推导 / 外部来源（无来源标【待核实】）
建议：最小修法（不重写方案）
```
