# HANDOFF 交接快照（2026-12-08 13:10 · v0.9.17 审核交接）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；跨端规则见 `AGENTS.md`。

## 1. 核心目标
- **终局目标**：净室自研 iOS 引航 / 辅助靠泊 App「领航助手」（© 2026 jamieyeoh），产出无签名 IPA 供用户自行重签。本轮已完成三款参考软件全量拆解对标及 A+B 组落地，现交由 **Claude Code 进行代码审核与风险复核**。
- **验收标准（DoD）**：① 复核 `272583c..177659e` 全部改动无安全回归、并发竞争、主线程阻塞或契约违规；② `./scripts/check.sh` 全绿、`~/.agents/bin/agent-doctor` `FAIL 0｜WARN 0`；③ 确认无阻断项后进入真机重签实测。

## 2. 已锁定数据与约束
- **工具链与基线**：iOS 27.0、Xcode 27.2、Swift 6.4.2、XcodeGen 2.49.0、MapLibre Native 7.1.0；SPM 包（`NaviCore` / `S57Kit`）Swift 6，App 壳 Swift 5。
- **净室与合规红线**：严禁解密 FairPlay / SENC / S-63；参考软件拆解产物隔离在仓库外 `~/Developer/_research/navi-copilot/audit-2026-12-08/`，严禁入库。
- **潮汐合规**：官方 485 站停用客户端直连 NMDIS 网页抓取，统一走新加坡中转 `https://relay.example.com:8443/api/v1/tide/{ports,data}` + 本地缓存 + 37 港调和回退；中转返回 `offline_harmonic` 必须拒收。
- **导航安全红线**：`HDM` 严禁进真艏向融合；`HDG` 仅在本句含有效磁差时换算；`ZDA` 与本机 UTC 偏差 >10 s 停用 VDO 秒戳扣减；跨源速度/位置天线须经 `ShipKinematics.translateVelocity` 刚体折算；回放须以 `RecordLine.monotonic` 物理时钟驱动；未更新 `.001+` 图幅禁算 UKC。
- **提交流程**：禁止 `--no-verify`；提交末尾须带 `Agent: claude-code`（由接手端填写）。

## 3. 当前完成进度
- **本轮提交链（`main`，工作区干净，共 49 文件 `+3331/-637`）**：
  - `272583c`：0.9.16+ 既有未提交基线归档。
  - `6bd80eb`（Core / S57）：
    - `NaviCore/NMEA/StandardSentences.swift` & `OwnShip/OwnShipFusion.swift`：`HDM` 隔离、`HDG` 严格磁差、`ZDA`/`VBW`、时钟偏差保护。
    - `NaviCore/Kinematics/ShipKinematics.swift` & `ManoeuvringAids.swift`：刚体速度折算、扫海宽度、Trial ROT、停船估算、等距圈、EBL/VRM。
    - `NaviCore/AIS/AISMessage.swift` & `Targets/AISTargetStore.swift`：Type 4/9/14/21（虚实 AtoN）与 30 点尾迹。
    - `NaviCore/Berthing/BerthLine.swift` & `Berthing.swift`、`Route/AnchorWatch.swift` & `RouteNav.swift`、`Devices/ProprietarySentences.swift`：Centerline/GPX/STS、15% 肩点、250 m/30° 优选、WOL、锚位监控、PPU 专有句。
    - `S57Kit/Portrayal/Portrayal.swift` & `S57/GeoJSON.swift` & `Dataset.swift`：中文名/灯质、`SLCONS` 共线简化、安全水深扫描、`DRGARE` 属性输出。
    - 单测与构建：`BenchmarkEnhancementsTests.swift`、`PortrayalAndSLCONSTests.swift`、`docs/spec/SPEC.md`、`scripts/build_ipa.sh`（修 Bash 3.2 `${OUT}（`）。
  - `266e1e5`（App 层）：
    - 接入与存储：`BLEPilotSource.swift`、`LogRecorder.swift`、`ReplayEngine.swift`、`ConnectionModel.swift`（`@ObservationIgnored` 环形缓冲 2 Hz 同步、双路 Extra/BLE）、`OfficialTideService.swift`、`ChartStore.swift`（`cacheVersion` v4）。
    - 地图与解耦：`AppCoordinator.swift`、`S57MapLayer.swift`（`DEPARE`+`DRGARE`、`pickFeatures`）、`AISMapLayer.swift`、`NavToolsLayer.swift`、`OwnShipLayer.swift`、`MapController.swift`（高温降帧）、`S57PickSheet.swift`。
    - 双端 UI：`ContentView.swift`（iPad 分屏 / iPhone 3 档抽屉、`pin.circle`）、`BerthGaugeView.swift`、`BerthView.swift`、`TargetListView.swift`、`SourcesView.swift`、`TideSection.swift`（`ukcDatumSignature`）、`SettingsView.swift`。
  - `177659e`（文档）：`/learn` 沉淀 4 条 P2 项目经验至 `AGENTS.md` §7。
- **已通过验证**：
  - `./scripts/check.sh` 退出 0（NaviCore 203 项 / 53 套件、S57Kit 14 项 / 6 套件、XcodeGen + App 模拟器构建、`agent-doctor` `FAIL 0｜WARN 0｜OK 9`）。
  - 双端模拟器（`iPhone 18 Pro` & `iPad Pro 11-inch (M5)`）经 `build/DD-sim` 安装启屏截屏验收通过；`./scripts/build_ipa.sh 0.9.17` 产出 `build/NaviCopilot-0.9.17.ipa`（7.4 MB）。

## 4. 下一步待办指令（Claude Code 审核清单）
1. **基线核验**：先运行 `~/.agents/bin/agent-doctor` 与 `git log --oneline -5`，审阅 `git diff 272583c..177659e`。
2. **导航安全门与数值逻辑复核（P0）**：重点检查 `OwnShipFusion.swift`（`HDM`/`HDG`/`ZDA` 边界与 `stale` 超时）、`ShipKinematics.swift`（刚体速度折算符号约定）、`ManoeuvringAids.swift`（`StoppingEstimator` 除零/异常加速度防护）、`Berthing.swift`（15% 肩点与 STS 相对速度计算）。
3. **并发、主线程与资源生命周期复核（P0）**：重点检查 `ConnectionModel.swift`（2 Hz 定时同步、双路数据源竞态、`Task` 取消）、`BLEPilotSource.swift`（CBCentralManager 代理线程与重连）、`LogRecorder.swift`（20 MB 分卷文件句柄安全）、`ReplayEngine.swift`（倍速暂停/拖拽 seek 竞态）。
4. **S-57 与地图图层复核（P1）**：检查 `S57MapLayer.swift`（`DEPARE`+`DRGARE` 谓词、`pickFeatures` 性能与 MapLibre 7.1.0 兼容性）、`AISMapLayer.swift` / `NavToolsLayer.swift` 图层 ID 冲突与清理逻辑、`ChartStore.swift` 缓存升级迁移路径。
5. **潮汐合规与 UKC 门禁复核（P1）**：检查 `OfficialTideService.swift`（确认无残留 NMDIS 直连与 `offline_harmonic` 拒收逻辑）与 `TideSection.swift`（`ukcDatumSignature` 在切港/切源/切图幅与未更新 `.001+` 时的复位/拦截）。
6. **输出审核报告并收敛**：按严重级别（S0/S1/S2）给出审核结论与精确 `文件:行号`；若有必改项则修复并重跑 `./scripts/check.sh` 与 `./scripts/build_ipa.sh 0.9.17`，无阻断项则通知用户进行真机企业重签与 M1.5 实船测试。
