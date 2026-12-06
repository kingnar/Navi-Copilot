# HANDOFF（四栏快照）

## 1. 核心目标
净室自研 iOS 引航 / 辅助靠泊 App「领航助手」，产出无签名 IPA（用户自行重签）。完整方案：`docs/PLAN.md`；规格：`docs/spec/SPEC.md`。

## 2. 已锁定数据与约束
- 方案已获用户批准（2026-12-06），v1.0 范围全部保留；每里程碑有会话上限，超 1.5 倍停手报告并把 ◇ 项移 v1.1。
- 拟购设备 KSN11-WB / CP3-BW 大概率是纯插头 → v1 靠泊必须在「AIS 级」可用；带 ROT 终端是另一分支。
- iPad / iPhone 同等精修；部署目标 iOS 17.0 暂定，待用户给设备型号与 iOS 版本后在 M0 定稿。
- 不解密 FairPlay / SENC / S-63；竞品笔记不入库（在 `~/Developer/_research/navi-copilot/`）。
- 工具链：Xcode 27.2、Swift 6.4.2、XcodeGen 2.49.0、MapLibre 7.1.0（exactVersion）；iOS 27.2 模拟器运行时已装（无需下载）。

## 3. 当前完成进度
- M0 骨架：契约、两个 Swift 包（各 1 个单测）、XcodeGen 工程、MapLibre 空壳（本地 style.json）、`build_ipa.sh` / `check.sh` / `setup.sh`、SPEC 初稿含 FMEA、Runbook 技能。iPad 模拟器已验证能启动并渲染地图背景。
- 实测：SPM 的 MapLibre 动态框架在 `CODE_SIGNING_ALLOWED=NO` 下会自动嵌入 `Frameworks/`。

## 4. 下一步待办指令
1. 用户拿 `build/NaviCopilot-0.1.0.ipa` 在真机重签并启动，回报结果（M0 退出标准之一）。
2. 用户提供：iPad/iPhone 型号、是否蜂窝版、iOS 版本、重签用免费 Apple ID 还是付费账号 → 定稿部署目标。
3. 收集第三方 NMEA/AIS 黄金样本（gpsd、pyais 等，逐个记录许可）。
4. 然后进入 M1 数据链路（NMEA/AIS 解析、源管理、记录回放、`navi-emitter`）。
