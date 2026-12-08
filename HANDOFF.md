# HANDOFF 交接快照（2026-12-08 · 0.9.20 Gemini 交叉审核全量修复完成，交接 Claude Code）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；规则见 `AGENTS.md`。

## 1. 核心目标
- 净室自研 iOS 引航 / 辅助靠泊 App「领航助手」，产出无签名 IPA 供重签。本轮：Gemini 对 `v0.9.19`（`cf18d07`）完成四维全量交叉审核，发现并闭环修复 **24 项确凿问题（S0 3 / S1 13 / S2 8）**，版本号推进至 `0.9.20`（build `40`），生成交接清单给 Claude Code。

## 2. 已锁定数据与约束
- 红线同 `AGENTS.md`：HDM 不入融合；HDG 仅本句磁差；ZDA 偏差>10 s 停用秒戳；跨源速度走 `translateVelocity`；回放由 `RecordLine.monotonic` 驱动；未更新 `.001+` 禁算 UKC；中转 `offline_harmonic` 拒收。
- 本轮新增锁定约束：
  - 演示船与回放**严禁**写入 `OwnShipStore`、`track.json` 或推进实船航线/走锚确认。
  - `mapFrame` 本船缺 SOG 或在航缺 COG 时 `ownMotion = nil`；船舶 `rows` 仅限 `.vessel`/`.sarAircraft` 且按 `mmsi` 确定性平局排序。
  - `BerthMonitor` STS 目标失效走 `dataLost`；锚更默认警戒半径按参考天线几何设为 `toBow + 80 + 35`。
  - 栅格底图（`isBase`）插入 `s57-anchor` 下方、叠加层插入上方（`N-68` 确证并修复）；`TileInterceptor` 禁用 `urlCache`。
- 完整交叉审核与接力清单：`docs/review/CLAUDE_CODE_HANDOFF_0.9.20.md`。

## 3. 当前完成进度
- 已完成 24 项修复（工作区未提交，未打 `v0.9.20` tag），`scripts/check.sh` 全绿（NaviCore 254 / S57Kit 27 / App Simulator 构建 / `agent-doctor` 0 FAIL），`ocean-relay` 离线全量桩测通过。
- **未验证（须下一阶段或人工确认）**：模拟器交互验收（含演示船/S-57 叠底图/iPad 旋转分栏/首连弹窗）、真机后台与 BLE/插头、服务器线上 `RELAY_TOKEN` 与 `pytest`、`build_ipa.sh 0.9.20` 实际出包。

## 4. 下一步待办指令（交给 Claude Code）
1. 审阅 `docs/review/CLAUDE_CODE_HANDOFF_0.9.20.md` 与当前 `git diff`，确认无误后按契约提交本地修改（`Agent: claude-code` 或 `human`）。
2. 在新加坡服务器确认 `RELAY_TOKEN` 后部署 `server/ocean-relay/{app,ocean_core}.py` 并跑 `pytest`。
3. 获批模拟器后 `xcodebuild … -derivedDataPath build/DD-sim build`，按清单 §5 执行 6 项实机/模拟器冒烟验收。
4. 用户确认后执行 `scripts/release.sh --version 0.9.20 --agent claude-code`（dry-run → `--confirm`）及 `scripts/build_ipa.sh 0.9.20`。
5. 规划下一阶段：`NavPipeline` 下沉 `NaviCore`（统一 Live/Demo/Replay 纯状态机）与流式回放。
