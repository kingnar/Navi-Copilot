# HANDOFF 交接快照（2026-12-08 · S-52 演进 P0 完成；P1a、P1b 完成）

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
- 分支 `feat/s52-p0-baseline`（基于 main@1baf020），P0 文档已提交；P1a 改动在工作区：`docs/spec/S52_PORTRAYAL_SPEC.md`（新）、`docs/testdata/README.md`、`THIRD_PARTY_NOTICES.md`、`CHANGELOG.md`、本文件。
- 已下载（仓库外 `~/Developer/_research/noaa-enc/`）NOAA 目录 52 MB + 8 幅旧金山湾图幅；其 `.000/.001+` 已拷到 `docs/testdata/s57/`（gitignore，暂无测试引用）。
- 发现：旧样例 `US5CA13M` 已不在 NOAA 当日目录。基线 `scripts/check.sh` 全绿（NaviCore 263 / S57Kit 27）。

## 4. 下一步待办指令
1. GPL 路线已定（2026-12-08，见 `docs/spec/S52_P5_REPORT.md` §4）：GPL v3 与 LICENSE 已落地；待核实 chartsymbols.xml / 光栅图集的具体许可；真机 Instruments 测性能；多条 TE 版式核对；P4 余项：线 / 面 SY 旋转与多符号、显示类别过滤手写图层、DEPCNT02 / COALNE 保持手写（性能与收尾、净室替换 GPL 数据）；DEPCNT02 / COALNE / DEPARE 经评估保持手写（DEPCNT02 / COALNE / DEPARE 等）、SNDFRM04 水深点符号化（面中心点）与符号化边界开关；DEPCNT02、COALNE 仍是手写层（DEPCNT02、SLCONS03、RESTRN01、COALNE）、线 / 面上的 `SY` / `TX`，再把手写图层逐个改成查表；显示类别 / 文字组过滤；补验扇形灯与孤立危险物。P3a–e、P4a（通用 AC / LS 线面）与 P4b（AP / LC 矢量图案）已完成，见 CHANGELOG。
2. P1b 已做：保存并应用 `.001+`（失败容错、更新包并入、`unappliedUpdates`）、M_COVR 覆盖（`ChartInfo.coverage`，`cacheVersion` 5）、`activeChartDatumNote` 按覆盖判定、同级图幅按比例尺叠放。
3. **P1b 决定不做（2026-12-08 实测）**：①M_COVR 遮罩层——模拟器用 8 幅旧金山湾图幅验证，高优先级图幅自己的不透明水深面 / 陆地面已盖住下方低优先级内容，遮罩肉眼无差别；且遮罩会把「高优先级图幅无数据而低优先级有」处的信息（可能是危险物）也盖掉，不符合宁多勿漏。②按使用带合并图层 / 数据源——8 幅共 176 层仍 60 fps，暂无性能依据；需要时再做。③低带文字防吞字——MapLibre 自上而下放置符号，低带图层在下不会挤掉高带，无需处理。
4. 待核实：更新指针 / 坐标「插入」索引语义（现按首个新项落在 `ix`，真实数据下环全闭合，S-57 原文条款未核）；RVER 严格 +1 校验是否误伤其他生产者；SPEC §9 中 CSP 与 S-52 4.0.x 的差异靠 NOAA 并排核对；MapLibre 环境缓存 `key=`、N-46、BLE #23、真机项。
