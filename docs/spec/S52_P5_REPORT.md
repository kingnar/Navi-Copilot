# S-52 表达管线 P5：性能基线与 GPL 数据替换清单

> 日期：2026-12-08｜状态：基线已量；**用户已确定走 GPL 路线（§3.1）**，不做数据替换

## 1. 性能基线（仅模拟器，非真机）
| 项 | 数值 | 说明 |
| :--- | :--- | :--- |
| 每幅图层数 | 39 | 面 9（水深 5 + 陆地 + 通用填充 / 图案 + SLCONS）、线 15、水深点 6 桶、其余符号 / 文字 / 圆点 9；P2 前为 22 |
| 样例图幅 | 8 幅 NOAA ENC（旧金山湾） | 共 312 个样式图层 |
| GeoJSON 总量 | 86.2 MB（最大 US4CA2BK 34.1 MB） | 共 34 618 个要素（线 / 多线 20 869、点 9 611、面 4 138） |
| 帧率 | 界面角标显示 60 fps（z12.5 – z17 各视口） | 模拟器跑在 Mac 上，**不代表 iPhone**；未做真机或 Instruments 测量【待核实】 |

**风险点（未量化）**：①图层数随图幅线性增长，8 幅即 312 层；②`MapController.regionDidChange` 在 SCAMIN 缩放桶变化时对每幅图重设约 16 个图层谓词；③US4CA2BK 单文件 34 MB 的 GeoJSON 在 MapLibre 里是整体解析。建议真机上用 Instruments 测一次进入 / 退出缩放桶的耗时再决定是否合并图层或改瓦片化。

## 2. GPL 派生物清单（分发 IPA / 源码前必须处理）
| 资产 | 路径 | 来源 |
| :--- | :--- | :--- |
| 符号图集 | `App/Resources/S52/rastersymbols-{day,dusk,dark}.png` | OpenCPN 光栅符号 |
| 符号坐标表 | `App/Resources/S52/symbols.json` | 由 `chartsymbols.xml` 生成 |
| 查找表（点 / 线 / 面） | `App/Resources/S52/lookups-s52.json` | 由 `chartsymbols.xml` 生成 |
| HPGL 图案 / 线型 | `App/Resources/S52/hpgl.json` | 由 `chartsymbols.xml` 生成 |
| 调色板 | `App/Sources/Map/S52Palette.swift` | 由 `chartsymbols.xml` 生成 |
| 条件符号逻辑移植 | `Packages/S57Kit/.../Hazard.swift`（OBSTRN04 / WRECKS02 / UDWHAZ）、`Light.swift`（LIGHTS06）、`Quality.swift`（QUAPNT01）、`Restrict.swift`（RESARE02 / RESTRN01）、`PointLookup.swift`（查找匹配规则） | 转述自 `s52cnsy.cpp` / `s52plib.cpp` |
| 生成脚本 | `scripts/gen_s52_tables.py` | 自写，但输入是上面的 GPL 文件 |

## 3. 替换路线（用户 2026-12-08 选定 §3.1，其余未执行）
1. **按 GPL 开源本 App**：不改数据，在分发时随附完整源码并以 GPL 兼容条款发布；与「产出无签名 IPA、用户自行重签」兼容，但整个 App 须按 GPL 开放。
2. **改用 IHO 原文派生数据**：向 IHO 取得 S-52 PresLib（颜色表、查找表、符号库、条件符号过程文字）并按其许可使用。**PresLib 的再分发条款我没有查到明文【待核实】**，须先确认许可是否允许随 App 分发。
3. **净室自制**：自绘符号 / 图案（HPGL 数据本身可由 IHO 文本重做）、自写查找表与条件符号逻辑，只以 S-52 公开文字为规格。工作量最大（约 600 个符号），但许可最干净。

建议先做 §3.1 / §3.2 之间的许可确认（一封询问 IHO 的邮件即可），再决定是否值得做 §3.3；在此之前 IPA 只限个人自用。

## 4. 决定记录（2026-12-08）
- 用户确定：**使用 GPL 数据**（§3.1）。后果：分发 IPA 给他人时，整个 App 须以 GPL 兼容条款开源并随附完整源码；用户 2026-12-08 确定 **GPL v3**，已添加根目录 `LICENSE`（gnu.org 官方全文）。
- 用户另述「PresLib 可随 App 再分发」：**我未能核实**；`THIRD_PARTY_NOTICES.md` 记载这些 IHO 文档自带「禁止未经许可复制与再分发」的版权声明，二者冲突。本仓库因此仍不入库、不分发 IHO 原文；GPL 路线也不依赖它（App 用的是 OpenCPN 的派生数据，而非 PresLib 原文）。若要分发 IHO 原文，须先有书面许可依据。
- 已核实（2026-12-08）：OpenCPN 仓库 `data/copyright` 将 `data/s57data/*`（含 `chartsymbols.xml`、光栅符号图集）与 `libs/s52plib/*` 标为 GPL-2+，可并入 GPL v3；`LICENSING` 称项目文件为 GPLv2+。依据是 OpenCPN 自述，其下 IHO 内容的再分发权仍未核实。
- App「关于」页已加「版权与开源许可」与 GPL v3 全文页（`LICENSE` 随包）；源码获取方式目前写「向开发者索取」，**尚无公开仓库地址**，对外分发前须补。
