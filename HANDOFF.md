# HANDOFF（四栏快照 · 2026-12-08 · v0.9.16+）

> 只保留当前快照；逐版本历史见 `git log` 与 `CHANGELOG.md`。

## 1. 核心目标
净室自研 iOS 引航 / 辅助靠泊 App「领航助手」（© 2026 jamieyeoh），产出无签名 IPA 由用户自行企业证书重签。方案 `docs/PLAN.md`，规格与 FMEA `docs/spec/SPEC.md`，在线源准入表 `docs/spec/TILE_SOURCES.md`。

## 2. 已锁定数据与约束
- 设备与工具链：iOS 27.0 部署目标，Xcode 27.2、Swift 6.4.2、XcodeGen 2.49.0、MapLibre 7.1.0。
- 净室合规：不解密 FairPlay / SENC / S-63；竞品分析不入库；密钥只走 Keychain / 服务器，禁读/打印 `.env*`。
- 提交纪律：提交须带 `Agent: antigravity` trailer，禁 `--no-verify`；当前工作区未提交，等待用户审阅确认。

## 3. 当前完成进度
- **矢量/航迹重构与全库审计优化已完成（工作区未提交）**：
  - `NaviCore` 传输与融合加固：`TCPSource` 重连成功重置 1s 退避、`UDPSource` `O_NONBLOCK` 循环排空、`StandardSentences` 新增 `GLL`/`HDG`、新增 `VelocityFilter`（1.5 kn 尖峰两步剔除 + τ=1.5s EMA + 低速 COG 保持）与 `PositionVelocityOLS`（纯 GGA/GLL 位置回归算 SOG/COG）、新增 `RotSmoother`（τ=3.0s EMA + 2.0/1.5 °/min 迟滞）与 `DisplayExtrapolator`（≤2.5s 仅海图外推）。
  - `NaviCore` 几何与轨迹：`Geometry` 新增 5 顶点尖首船体与小比例尺船标、`BerthLine`/`Berthing` 修复凹角法线跳变并输出 `footPoint`、新增 `TrackRecorder`（15m / 3m+30s 抽稀、12,000 点上限、MMSI 分段、渐隐实线与 6min 圆点）、`OwnShipGraphics` 重构首/中/尾正交分量矢量（`ROT=0` 平行靠泊全程可用，保留弯曲弧切换）、视口边缘恒定实线艏向线、实心三角箭头与 1–4 艘渐隐预测轮廓。
  - `App` 渲染与设置：`OwnShipLayer` 重构为带双层底衬（Casing）的数据驱动图层（修复 `NSPredicate` 参数），`MapController` 支持双模历史轨迹、AIS 矢量联动全局 `T`（含 `.safe`）与脏检查，`BerthAlarm` 闲置释放音频会话，`SettingsView` 补齐开关。
- **PPU / 引航插头即插即得本船动静态与分项手填备选已完成（工作区未提交）**：
  - `PlugAutoScanner` + 22 款主流设备预设 + 按 Wi-Fi `/24` 记忆端点；TCP 建连默认发送 IEC 61162-1 `$ECAIQ,SSD*37` / `$ECAIQ,VSD*32`（3s 补发 1 次，带纯只读开关）消灭 6 分钟静态盲窗。
  - 解码 `$--SSD` / `$--VSD` / `$--GNS` (RTK) / `$--HDM` / `$--DPT` / `$--DBT` / `$--MWV` / `$--RSA` 及 AIS Type 19；修复 `VDM->VDO` 预收割去重影；新增 `OwnShipDatabase`（`ownships.json` 按 MMSI 秒恢复）与 `DualAntennaEstimator`。
  - `OwnShipProfile` 升级为三项独立自动/手填备选与双天线解耦，`effectiveDims == nil` 严格实船安全门（禁拿 190m 演示值假算靠泊）；`OwnShipFusion` 默认启用高频 NMEA 真艏向并支持坏 AIS 艏向/ROT 独立屏蔽及航向安装偏置；新增 `OwnShipQuickSheet` 与海图左上状态胶囊及换船登轮横幅。
- **质量门全绿**：`scripts/check.sh` 退出 0（NaviCore 195 项单测、S57Kit 12 项单测、XcodeGen + App 模拟器构建、`agent-doctor` FAIL 0｜WARN 0），并在 `iPhone 18 Pro` 模拟器（`build/DD-sim`）实机启动截屏验收通过。

## 4. 下一步待办指令
1. 用户审阅当前改动；若需提交，使用 `Agent: antigravity` trailer 提交本地变更（禁止 `--no-verify`）。
2. 真机插头实测：验证实船靠泊平行横移首中尾正交矢量、GLL/HDG 融合、纯 GGA 回归兜底及 τ=3s ROT 平滑手感；M1.5 实录后标定阈值。
