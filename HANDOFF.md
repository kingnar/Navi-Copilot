# HANDOFF 交接快照（2026-12-08 · 0.9.20 复核补修完成，待提交 / 用户确认发布）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；规则见 `AGENTS.md`。

## 1. 核心目标
- 净室自研 iOS 引航 / 辅助靠泊 App「领航助手」，产出无签名 IPA 供重签。本轮：Claude Code 复核 Gemini 的 24 项修复，补修 #1 / #10 并新增 C-01 ~ C-17，发布前等待用户确认。

## 2. 已锁定数据与约束
- 红线同 `AGENTS.md`（含新增「模式闸门」条）。
- 演示 / 回放严禁写 `OwnShipStore`、`track.json`、实船航线、锚更、录制；闸门为 `allowsLiveSideEffects`。
- `lastOwnMMSI` 回退仅 12 h 内且须标「未确认」；演示 MMSI `412000001` 非演示时忽略。
- 无用户确认不得 `release.sh --confirm` / `--push`。

## 3. 当前完成进度
- 修复已实现：`scripts/check.sh` 全绿（NaviCore 263 / S57Kit 27 / 体检 0 FAIL）；relay 临时 venv 22 passed；模拟器实测通过（声音 / 触感 / 12 h 过期仅单测）。
- 交接单：`docs/review/GEMINI_REVIEW_HANDOFF_0.9.20.md`。

## 4. 下一步待办指令
1. 用户确认后 `scripts/release.sh --version 0.9.20 --agent claude-code`（dry-run → 展示 → `--confirm`），再 `scripts/build_ipa.sh 0.9.20`。
2. 服务器部署 `server/ocean-relay/{app,ocean_core}.py` 并跑 pytest（需 pytest/fastapi/numpy）。
3. 待核实：MapLibre 环境缓存 `key=`、N-46、BLE #23、真机项。
4. 下一阶段：`NavPipeline` 下沉 NaviCore、UDP 锁发送方 IP、CPA 声音开关、流式回放。
