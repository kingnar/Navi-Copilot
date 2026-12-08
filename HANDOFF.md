# HANDOFF（四栏快照 · 2026-12-08 · v0.9.17）

> 只保留当前快照；逐版本历史见 `git log` 与 `CHANGELOG.md`。

## 1. 核心目标
净室自研 iOS 引航 / 辅助靠泊 App「领航助手」（© 2026 jamieyeoh），产出无签名 IPA 由用户自行企业证书重签。方案 `docs/PLAN.md`，规格与 FMEA `docs/spec/SPEC.md`，在线源准入表 `docs/spec/TILE_SOURCES.md`。

## 2. 已锁定数据与约束
- 设备与工具链：iOS 27.0 部署目标，Xcode 27.2、Swift 6.4.2、XcodeGen 2.49.0、MapLibre 7.1.0。
- 净室合规：不解密 FairPlay / SENC / S-63；三款参考软件拆解产物隔离在仓库外 `~/Developer/_research/navi-copilot/audit-2026-12-08/`，严禁入库。
- 潮汐合规：官方 485 站仅走自有新加坡中转 + 本地缓存 + 离线 37 港调和回退，已停用客户端直连 NMDIS 网页抓取。
- 提交纪律：提交须带 `Agent: antigravity` trailer，禁 `--no-verify`。

## 3. 当前完成进度
- **三款竞品全量拆解对标与 A+B 组全量实施已完成（v0.9.17）**：
  - **S0/S1 缺陷清零**：彻底隔离 `HDM`、严格 `HDG` 磁差、`ZDA` >10 s 时钟偏差停用秒戳扣减、跨源位置/速度刚体折算、统一单调时钟与 `ReplayEngine` 物理时钟倍速回放、主线程 100 Hz 环形缓冲节流与 `LogRecorder`（20 MB 分卷/30 天清理/导出提示）、`ukcDatumSignature` 基准复位。
  - **核心功能加强**：AIS Type 4/9/14/21（虚拟/实体 AtoN）与 30 点尾迹/过滤/详情；NMEA `ZDA`/`VBW` 与 PPU 专有状态；BLE（`0xFFE1`/NUS）与第二路并发 `Extra` 源；扫海宽度、Trial ROT、停船估算、等距圈、EBL/VRM、机动/过境预设、WOL、Anchor Watch；靠泊 15% 肩点/四角切换、250 m/30° 优选、Centerline、STS 动态并靠、GPX 导入、`cm/s|m/s|kn` 切换；S-57 `DRGARE` 疏浚区、`SLCONS`/`BERTHS`/AtoN 图层、点击查属性及一键提泊位线。
  - **架构与双端布局**：拆分 `AppCoordinator` 与 `S57MapLayer`/`AISMapLayer`/`NavToolsLayer`，接入高温降帧、iPad 横屏分屏与 iPhone 3 档可折叠靠泊抽屉。
- **质量门全绿**：`scripts/check.sh` 退出 0（NaviCore 203 项单测、S57Kit 14 项单测、XcodeGen + App 模拟器构建、`agent-doctor` FAIL 0｜WARN 0），iPhone + iPad 双端模拟器启动验收与 `build_ipa.sh 0.9.17` 自检通过。

## 4. 下一步待办指令
1. 真机企业重签安装 `build/NaviCopilot-0.9.17.ipa`，实测 BLE/WiFi 引航插头接入、iPad 分屏与 iPhone 3 档抽屉手感。
2. 上船 M1.5 实录后标定滤波与靠泊阈值，回填 `docs/spec/SPEC.md`。
