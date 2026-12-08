# HANDOFF 交接快照（2026-12-08 · 0.9.19 全量审核修复，待模拟器验收）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；规则见 `AGENTS.md`。

## 1. 核心目标
- 净室自研 iOS 引航 / 辅助靠泊 App「领航助手」，产出无签名 IPA 供重签。本轮：对 0.9.18 做全方位审核（73 项：S0 7 / S1 30 / S2 32 / S3 4）并修复；产出给 Gemini 的复核清单。

## 2. 已锁定数据与约束
- 红线同 `AGENTS.md`：HDM 不入融合；HDG 仅本句磁差；ZDA 偏差>10 s 停用秒戳；跨源速度走 `translateVelocity`；回放由 `RecordLine.monotonic` 驱动；未更新 `.001+` 禁算 UKC；中转 `offline_harmonic` 拒收。
- 本轮新红线：靠泊告警由 `BerthMonitor` 驱动（不得再挂在视图 `.task`）；无效数据一律「未评估 / 数据丢失」，禁止画成「远离 / 正常」；主动 AIS 查询 `$ECAIQ` 默认关闭、首次连接询问；中转服务未设 `RELAY_TOKEN` 默认拒绝。
- 后台决策：不加 `audio` 后台保活；进后台只发本地通知「后台不监视」。
- 审核结论与逐项状态：`docs/review/2026-12-08-v0.9.18-full-audit.md`；Gemini 复核清单：`docs/review/GEMINI_REVIEW_HANDOFF_0.9.19.md`。

## 3. 当前完成进度
- 已本地提交（未推送、未打 tag）：批 1+2 告警与算法；批 3 S-57 / 海图完整性；批 4 安全与发布；批 5 文档。`scripts/check.sh` 全绿（NaviCore 247 / S57Kit 25 / App 构建 / doctor 0 FAIL）。
- `project.yml` 已改 0.9.19 / build 39；`build_ipa.sh` 版本必填并 `plutil` 自检（**尚未实际出包验证**）。
- **未验证**：模拟器交互验收（模拟器访问未获批准）；真机后台 / BLE / 插头行为；ocean-relay 的 pytest（本机无 pytest，仅做了语法与函数级自检）；服务器线上 `RELAY_TOKEN` 是否已设。
- **未修（已入 Gemini 清单）**：N-20/21/27/29（部分）/47/50/52/65–69/72/74；N-46 待核实；`NavPipeline` 下沉、App 测试 target、流式回放。

## 4. 下一步待办指令
1. 用户在服务器 `ocean-relay` 确认已设 `RELAY_TOKEN`（或显式 `RELAY_ALLOW_ANON=1`），再部署新 `app.py`。
2. 获批模拟器后：`xcodebuild … -derivedDataPath build/DD-sim build`、`simctl bootstatus -b`，验收：靠泊告警切页持续、断数据源出现「数据丢失」、锚更走锚有声、本船过期目标显示「未评估」、iPad 分栏旋转后 fps 不翻倍、首连弹出主动查询询问。
3. `scripts/release.sh --version 0.9.19 --agent claude-code`（dry-run）→ 给用户看 → 用户确认后 `--confirm`；之后 `scripts/build_ipa.sh 0.9.19` 并核对包内版本。
4. 提醒用户执行 `/learn` 把本轮经验沉淀（AGENTS §7 已先写入要点）。
