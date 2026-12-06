# 变更日志

格式遵循 [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/)。由 `scripts/release.sh` 把 `[Unreleased]` 归档为版本段。

## [Unreleased]

### Added
- M1 数据链路：NMEA/AIS 解码（gpsd 黄金样本通过）、卡尔曼艏向/ROT、本船融合、TCP/UDP 传输、记录与回放、`navi-emitter` 场景发生器、App「数据源」页
- 初始化跨端项目契约 v1（创建端：claude-code）
- M0 骨架：NaviCore / S57Kit 两个 Swift 包、XcodeGen 工程、MapLibre 7.1.0 空壳（本地 style.json）、`build_ipa.sh` 无签名打包与自检、SPEC 初稿（含 FMEA）、`navi-ios-build` Runbook 技能
