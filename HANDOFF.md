# HANDOFF（四栏快照 · 2026-12-07 · v0.9.16）

> 只保留当前快照；逐版本历史见 `git log` 与 `CHANGELOG.md`；验证 / 未验证矩阵与风险表见 `docs/review/GEMINI_REVIEW_HANDOFF.md` §6–§8。

## 1. 核心目标
净室自研 iOS 引航 / 辅助靠泊 App「领航助手」（© 2026 jamieyeoh），产出无签名 IPA 由用户自行企业证书重签。方案 `docs/PLAN.md`，规格与 FMEA `docs/spec/SPEC.md`，在线源准入表 `docs/spec/TILE_SOURCES.md`。

## 2. 已锁定数据与约束
- 范围与里程碑 M0–M8 经用户批准；每里程碑会话上限，超 1.5 倍停手报告并把 ◇ 项移 v1.1。iPad 与 iPhone 同等精修。
- 设备：用户主力 iPhone 15 Pro Max（iOS 27.0.1）；另有 iPad Pro 11 寸一代（仅 WiFi，无蜂窝 → 船上按完全离线设计）。部署目标 iOS 27.0。工具链：Xcode 27.2、Swift 6.4.2、XcodeGen 2.49.0、MapLibre 7.1.0（exactVersion）；iOS 27.2 模拟器已装。
- 插头事实（用户确认）：KSN11-WB / CP3-BW **无 ROT、有 GNSS、WiFi+蓝牙** → 融合默认：位置 / SOG / COG 与艏向 / ROT 按固定优先级自动选源（无手动指定入口）；v1 为单一天线参考点，不做分源天线换算（见 SPEC §1）；靠泊精度只到「AIS 级」；终端级与零偏校核降为 v1.1。
- 净室：不解密 FairPlay / SENC / S-63；竞品笔记不入库（在 `~/Developer/_research/navi-copilot/`）。密钥只走 Keychain / 服务器；禁读 / 打印 `.env*`。
- 提交纪律：trailer `Agent: claude-code` + `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`；禁 `--no-verify`；**无 git remote，未推送，未打 tag**。推送 / 打 tag / `release.sh --confirm` 必须用户确认；用户当前决定「先不发布」。
- 版权：「© 2026 jamieyeoh. 保留所有权利。」（关于页、Info.plist、README、THIRD_PARTY_NOTICES）；未选开源许可证。
- 在线数据：风 / 气压 Open-Meteo（默认 ECMWF IFS）；浪 / 海流 Copernicus Marine 经自建中转（`server/ocean-relay/`，部署在 oci-sg `/opt/ocean-relay`，端口 8789，Caddy 路由 `/api/v1/ocean/*`，备份 `/etc/caddy/Caddyfile.bak.20261207_ocean`；账号凭证只在服务器，由用户本人登录）；官方潮汐 485 站无书面授权依据（用户知情后使用，经中转）。
- 夜间显示：窗口级调光层 `ThemeVeil`（正片叠底）+「夜间亮度」滑块（默认 0.45）；红光为纯红单色。

## 3. 当前完成进度
- M0–M7 全部完成；M8 收尾完成（关于 / 免责声明、前后台生命周期、FMEA 验收记录、图标、版权）。`release.sh --version 1.0.0` dry-run 通过，**未执行**。
- 质量门：`scripts/check.sh` 全绿（NaviCore 179 测试、S57Kit 12 测试、App 模拟器构建、契约体检）；中转服务 17 个 pytest。
- 产物：`build/NaviCopilot-0.9.16.ipa`（build 37）。
- 本轮（0.9.3–0.9.16，0.9.16 = 本船图形重做：统一运动学、固定艏向线、按时间定长带刻度的弯曲航迹矢量、首中尾预测弧线、支点、预测校核；0.9.15 = 航行 / 助泊趋势着色线 + 首中尾速度矢量（左红右绿，1 秒刷新，按船长放大定标）+ 底部条 3 秒收起；0.9.14 = 底部署名 / 免责条启动显示 8 秒后自动收起；0.9.13 = 本船静态信息默认全自动（AIS 类型 5/24），手填备选；0.9.5 = 告警冗余编码 + 红光按钮可读性）：天气并行取数 / 增量上图 / 小幅移动不作废 / 格点吸附 0.05°；夜晚与红光改调光层（模拟器验证）；新图标（`scripts/gen_icon.swift`）；jamieyeoh 署名；CHANGELOG 整理。
- 已提交：HEAD 前后见 `git log -3`；审核交接清单 `docs/review/GEMINI_REVIEW_HANDOFF.md` 已生成，待用户送 Gemini。
- **未验证（要点）**：0.8.3 之后多数功能未在真机复测（含天气并行取数、调光层、图标）；真实设备语句 / ROT / 单客户端占用；M1.5 实录与全部阈值标定；真实 ArcGIS / WMS / MBTiles / 文件选择器；MapTiler 真实密钥；天地图条款；静音键与中断下的告警声。

## 4. 下一步待办指令
1. 用户把 `docs/review/GEMINI_REVIEW_HANDOFF.md`（及仓库）交 Gemini 审核；结果回来后逐条分类「采纳 / 驳回 / 待验证」，只改被采纳项。
2. 用户装 0.9.16 真机复测（含：矢量时间 / 直线开关手感、预测校核数值（AIS 级下误差量级）、ROT 时龄是否常超 15 s 导致弯曲被禁、红光下趋势线 / 矢量线左右能否靠线型分辨、助泊矢量长度是否合适（设置可调档）、插头是否输出类型 5/24、数据源页「本船数据获取」是否转绿、尺寸与引航卡是否一致）：天气页数据源两行状态（哪行变红回报文字）、夜晚 / 红光亮度与可读性、图标显示。
3. 审核（Gemini 0.9.5）处置见 docs/review/GEMINI_REVIEW_TRIAGE_0.9.5.md，待办 P07/P08/P09/P11/P13–P16 等；红光单色告警分级已用形状 / 线型 / 文字补足（0.9.12，模拟器红光验证）；真机夜间肉眼可辨度待复测。
4. 中转服务鉴权：已于 2026-12-07 部署到 oci-sg 并启用（口令在服务器 /opt/ocean-relay/relay.conf，drop-in 为 ocean-relay.service.d/auth.conf；旧代码备份 app.py.bak.20261207_130215）；用户须自行查看口令并填入 App，真机未测。
5. M1.5：上船录 2–3 段真实靠泊数据，重标定新鲜度 / 滤波 / 精度等级 / 告警阈值 / 系泊抑制。
6. 发布：用户确认后 `scripts/release.sh --version 1.0.0 --agent claude-code --confirm`（本地 tag）；推送需再次确认。
7. v1.1 候选：OpenFreeMap 港区离线包（需自写限速下载器）、Wheel-over 线、物标点选、SLCONS/BERTHS→泊位线、安装位置标定、航向偏置、灯标 / 浮标符号、天气图标防重叠。
