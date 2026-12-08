# HANDOFF 交接快照（2026-12-08 · 0.9.18 审核修复 + 录制回放）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；规则见 `AGENTS.md`。

## 1. 核心目标
- 净室自研 iOS 引航 / 辅助靠泊 App「领航助手」，产出无签名 IPA 供重签。本轮：v0.9.17 审核结论（`docs/review/2026-12-08-v0.9.17-code-review.md`）+ S0/S1 修复 + CaptMate 式「录制数据 / 日志与回放」。

## 2. 已锁定数据与约束
- 红线同 `AGENTS.md`：HDM 不入融合；HDG 仅本句磁差；ZDA 偏差>10 s 停用秒戳；跨源速度走 `translateVelocity`；回放由 `RecordLine.monotonic` 驱动；未更新 `.001+` 禁算 UKC；中转 `offline_harmonic` 拒收。
- 录制：`NaviCopilot_yyyyMMdd_HHmmssZ[_n].nmealog`，20 MB 分卷（`_pN`），30 天只清自动录制文件，导入文件前缀 `Imported_` 永不自动清；可用空间<200 MB 自动停。
- 回放：实时源与录制暂停、停止后恢复；单次睡眠≤2 s；倍速 0.1–10×；停止/结束必须清管线。

## 3. 当前完成进度
- 已完成并通过 `scripts/check.sh`（NaviCore 232 / S57Kit 16 / App 构建 / doctor 0 FAIL）：S0-1、S1-1~6、S2-1~7；新 UI（`LogsReplayView`、ContentView 录制钮/REC 胶囊/回放横幅、数据源页入口）。
- **未验证**：模拟器交互验收（模拟器访问未获批准）；真实插头行为；导入 CaptMate 真实日志。
- S2-8/9/11/12/14 已修，S2-10 部分修复；仍未修：S2-13（待核实 `effectiveDims` 语义）、安全扫描器尚未接入 App、BLE 重连未经真机验证。
- 工作区有未提交改动，尚未提交。

## 4. 下一步待办指令
1. 获批模拟器后：`xcodebuild … -derivedDataPath build/DD-sim build`、`simctl bootstatus -b`，验收 录制→列表→4× 回放→seek→停止→实时源恢复；回放结束读数不得「新鲜」；播种 CaptMate 式与纯 NMEA 文件验证导入。
2. 修剩余 S2（优先 S2-8、S2-12）。
3. 确认后提交（trailer `Agent: claude-code`），再 `scripts/release.sh --version 0.9.18`（dry-run）。
