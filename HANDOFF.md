# HANDOFF 交接快照（2026-12-08 · S-52 演进 P0–P5 + A1–A6/B1–B3）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；规则见 `AGENTS.md`。

## 1. 核心目标
- 自研 iOS 引航 / 靠泊辅助 App「领航助手」，产出无签名 IPA 供重签。当前主线已完成：端侧 `S57Kit` + MapLibre 升级为 S-52 风格表达（P0–P5），以 NOAA ENC Online 同视口对比校准。方案见 `docs/spec/S52_PORTRAYAL_SPEC.md`、`docs/spec/S52_P5_REPORT.md`。

## 2. 已锁定数据与约束
- **许可**：用户 2026-12-08 定走 GPL v3（根目录 `LICENSE`；OpenCPN `data/s57data/*` 经其 `data/copyright` 标为 GPL-2+，已核实）。「关于」页已有版权与许可全文页。**用户口述「PresLib 可随 App 再分发」未核实且与 IHO 版权声明冲突**，仓库不入库、不分发 IHO 原文。
- 红线同 `AGENTS.md`；无用户确认不得 `release.sh --confirm` / `--push`；分支 `feat/s52-p0-baseline` 全部提交仅在本地，未推送。
- 手写图层（DEPARE / LNDARE / DEPCNT / COALNE / SLCONS / BRIDGE）**有意保留手写**：它们依赖用户可调的安全水深 / 安全等深线（DEPARE03、DEPCNT03 逻辑），查找表静态匹配做不到；现已通过 `dc` 接入显示类别过滤。
- **有意不做**：M_COVR 遮罩层（会盖掉高优先级图幅无数据处低优先级图幅里可能的危险物，且肉眼无差别）；按使用带合并图层（8 幅 176 层仍 60 fps，无性能依据）。如要推翻，须先有真机性能数据。
- 灯符号用的就是 S-52 图集的 LIGHTS11/12/13（查找表决定），与 NOAA 的外观差异是其自身渲染风格，未改。

- **一次性例外（2026-12-09，用户明确要求）**：为清除原中转域名，已改写并强推 main 与 `feat/s52-p0-baseline` 的历史（域名统一替换为占位符）；`AGENTS.md` 的「禁止改写已推送历史」红线仍然有效，此事不构成先例。改写前镜像备份：`~/Developer/_backup/Navi-Copilot-pre-scrub.git`（含旧域名，勿公开）。

## 3. 当前完成进度
- P0–P5、P4 补齐（显示类别覆盖手写层、QUALIN01 替换、线 / 面多符号与旋转、水深点小数下沉）均已提交，`scripts/check.sh` 绿；`cacheVersion` 38。
- 模拟器验收容器（iPhone 18 Pro）曾手工播种 8 幅旧金山湾图幅：把 `docs/testdata/s57/*.000/.001+` 拷到容器 `Library/Application Support/Charts/` 并写 `index.json`（`cacheVersion: 0`）即触发重建。

- 本轮（A1–A6、B1–B3）：OBSTRN/WRECKS 线面、AP| 位图图案、未知物标兜底、SY 容错、TOPMAR01、超比例尺 OVERSC01 + HODATA01、面文字、TE/TX 版式、SBDARE 底质缩写；模拟器已验面文字、FOULAR01、超比例尺斜线；顶标 / 问号 / 底质文字 / 线型障碍物未见实物。
- **待核实**：底质缩写与组合写法（凭 INT 1 记忆）、超比例尺阈值 1× vs 2×、DEPVAL01 未实现。
- B4–B6 已做（SNDFRM02 附加符号、三档尺寸、航海员选项五项），commit 见 git log；下划线与 CATZOC 图案细节、**实物尺寸档 ppi 近似**待真机核对。
- 已加固定视口清单与 `scripts/shoot_viewports.sh`；未做：NOAA 对照图人工补、S-64（可得性 / 许可待核实）。

## 4. 下一步待办指令
1. **用户已定（2026-12-09）**：公开源码于 github.com/kingnar/Navi-Copilot，合并进 main 后推 main 与功能分支；仍待决：未跟踪的 `CLAUDE_REVIEW_OF_GEMINI_PLAN*.md` 处置；中转地址已改为 xcconfig 注入（默认空）；旧提交历史里仍含该域名。
2. **真机**：Instruments 测缩放桶切换重设谓词耗时、8 幅共 ~312 层帧率；最大 GeoJSON 34 MB 的解析卡顿。
3. **缺样例未见实物**：线 / 面多符号旋转、多条 TE 点文字版式、扇形灯弧、孤立危险物、四色水深模式；「标准 / 基本」档与 NOAA 逐项对比。
4. 弱验证：文字组阈值（OpenCPN 的「组号 <20」规则，非 IHO 原文）；共岸边不画区域线型（单视口启发式）。
5. 发布：0.9.20 已打 tag，发布 IPA 步骤仍待用户确认。
6. 待办：联系 GitHub 支持清理旧提交哈希缓存；提交作者主机名仍在历史里；本地标签 v0.8.1 / v0.9.19 / v0.9.20 未推送（后两者哈希已随改写变化）。
