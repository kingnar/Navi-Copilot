# HANDOFF 交接快照（2026-12-08 · S-52 演进 P0 完成并提交）

> 只保留当前快照（≤80 行）；历史见 `git log` 与 `CHANGELOG.md`；规则见 `AGENTS.md`。

## 1. 核心目标
- 净室自研 iOS 引航 / 靠泊辅助 App「领航助手」，产出无签名 IPA 供重签。当前主线：按 Gemini v3 定稿 + Claude 评审，分阶段 P0→P5 把端侧 `S57Kit` + MapLibre 升级为接近 ECDIS（S-52）效果；方案细节见 `docs/spec/S52_PORTRAYAL_SPEC.md`。

## 2. 已锁定数据与约束
- 红线同 `AGENTS.md`；无用户确认不得 `release.sh --confirm` / `--push`。0.9.20 已打 tag，发布 IPA 步骤仍待用户确认。
- **S-52 路线**：保留 MapLibre；潮汐 / UKC 不得改写 S-52 水深着色（独立蒙版）；**图层按使用带（INTU 1..6）分组合并**，不跨带混合；不用 PMTiles 双轨。
- **用户 2026-12-08 决定先用 OpenCPN `chartsymbols.xml`（GPL）取颜色表与查找表**（偏离净室，原文存仓库外不入库；仅个人自用，分发前须替换，见 `S52_PORTRAYAL_SPEC.md` §7）。`AGENTS.md` 的「净室自研」措辞待用户决定是否改。
- IHO S-52 PDF 版权：仓库外存放（`~/Developer/_research/iho-s52/`），文档只转述不摘抄。
- **CSP 来源**：OpenCPN（3.x，§8）+ IHO 官方 S-101 Lua（§9，更接近 4.0.x，无 LICENSE 仅转述）；与 S-52 4.0.x 的差异用 NOAA ENC Online 同视口并排核对校准（用户决定，视口须覆盖各分支，否则标【待核实】）。
- 4.0.3 符号部分确认的 CSP：`SNDFRM04 SAFCON01 TOPMAR01 RESARE04 OBSTRN07 WRECKS05 UDWHAZ05 LIGHTS06 SLCONS04`；`SEABED01 DEPCNT03 DEPVAL02` 在 S-101 目录中存在，S-52 4.0.3 名称【待核实】，`OVERSC01` 未核。

## 3. 当前完成进度
- 分支 `feat/s52-p0-baseline`（基于 main@1baf020），P0 文档已提交：`docs/spec/S52_PORTRAYAL_SPEC.md`（新）、`docs/testdata/README.md`、`THIRD_PARTY_NOTICES.md`、`CHANGELOG.md`、本文件。
- 已下载（仓库外 `~/Developer/_research/noaa-enc/`）NOAA 目录 52 MB + 8 幅旧金山湾图幅；其 `.000/.001+` 已拷到 `docs/testdata/s57/`（gitignore，暂无测试引用）。
- 发现：旧样例 `US5CA13M` 已不在 NOAA 当日目录。基线 `scripts/check.sh` 全绿（NaviCore 263 / S57Kit 27）。

## 4. 下一步待办指令
1. 已有 `scripts/gen_s52_tables.py`（OpenCPN XML → `build/s52/colors.json` + `lookups.json`，输出不入库）。下一步：P1a 之后在 S57Kit 里消费这两份 JSON（先决定装进 App 资源还是运行时生成）。
2. 可并行开工 P1a：`S57Dataset` 拆成记录层 + 几何组装（黄金回归：重构前后现有样例输出逐项一致），再写 `S57Updater`（依据 S-57 Ed 3.1 §8 与 S-52 附录 1；RUIN + VRPC/SGCC/FFPC/FSPC + ATTF 0x7F；EDTN 变更作废旧更新、UPDN 跳号 Fail-Closed、重复导入同一 UPDN 拒绝）。
3. P1b：按使用带合并 + M_COVR 遮罩 + `ChartStore` 保存 `.001+` + `activeChartDatumNote` 改按 M_COVR；低带要素防吞字须覆盖点、面标注、沿线文字。
4. 待核实：MapLibre 环境缓存 `key=`、N-46、BLE #23、真机项。
