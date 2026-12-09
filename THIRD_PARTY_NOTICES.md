# 第三方声明

本项目自有代码与设计 © 2026 jamieyeoh，按 GPL v3 发布（见根目录 `LICENSE`）；源码公开于 https://github.com/kingnar/Navi-Copilot；以下为所用第三方组件与数据的来源与许可。

| 组件 | 版本 | 许可 | 来源 | 备注 |
| :--- | :--- | :--- | :--- | :--- |
| MapLibre Native（iOS，SPM） | 7.1.0 | BSD-2-Clause（待核实，以上游 LICENSE 为准） | https://github.com/maplibre/maplibre-gl-native-distribution | M0 引入 |
| XcodeGen | 2.49.0 | MIT | Homebrew | 仅构建工具，不入包 |
| gpsd 测试样本（AIS 日志 + 期望 JSON） | master（2026-12-06 下载） | BSD-2-Clause | https://gitlab.com/gpsd/gpsd | 仅测试用，见 docs/testdata/README.md |
| Natural Earth 陆地（ne_50m_land、ne_10m_land） | master（2026-12-06 下载） | 公有领域（Natural Earth 条款，以其官网为准【待核实】） | https://github.com/nvkelso/natural-earth-vector（geojson/） | 内置离线底图；原始文件 SHA256：50m `e874b27a51d146452be360cafb3cc50c86001074a67d534113e6534682f9826b`，10m `1ac90796408bc6ad6911d69448485d3c4dbf2190370080368a09976e1c9f7416`；由 `scripts/prep_basemap.py` 精简（坐标 4 位小数、10m 裁到 105–135°E / 15–45°N），产物 `App/Resources/style/basemap/` SHA256：land50 `0757733c8020f3fa60bb7f3c3786052315efa39c42ee6eea7bd1506699fae02e`，land10_cn `56e0314ce4f89390ceac74dc2e6c797a78e161aefa05a8e651eb041d5a03dae8`。1:1000 万 / 1:5000 万比例尺，岸线误差可达公里级，仅作概览底图，不得用于判断离岸距离 |
| 潮汐调和常数 `harmonic_constituents.json`（37 港） | 2026-12-07 复制 | 本人 weather-briefing 项目自有数据（由官方 NMDIS 逐时潮位拟合，派生方法见文件内 `derivation`） | `/Users/jamieyeoh/Developer/weather-briefing/ios/Resources/` | 随 NaviCore 资源打包；SHA256 `aa38864260285e00dad87aa5c641f56da6941b276e63b3aea79dc5723d31ea04`。预报为纯天文潮，拟合 RMSE 最大 20.14 cm，不含气象增减水；潮高基准为各站「在平均海面下 X cm」，与海图水深基准是否一致须人工核对 |
| S-57 对象类 / 属性码表 `s57objectclasses.csv`、`s57attributes.csv` | master（2026-12-07 下载） | MIT（GDAL） | https://github.com/OSGeo/gdal/tree/master/ogr/ogrsf_frmts/s57/data | 随 S57Kit 资源打包；SHA256 objectclasses `06acd7c27d8b9cc0e02db9136aff60c9c95cfad2f5c0cbbd9cdf8aa4d07d8716`，attributes `f4b6dfe2e82fea5e7ee433e13683292a3fa09bb66750428e4b1578f99a46d2de` |
| NOAA ENC 样例（US5MA22M、US5CA13M、US5MA1AM） | 2026-12-07 下载 | 美国政府作品（公有领域，NOAA 另有再分发与用户协议声明；其服务声明不适用于航行） | https://charts.noaa.gov/ENCs/ | 仅本地测试，不入库、不随 App 分发；SHA256 见 docs/testdata/README.md |

| NOAA ENC 旧金山湾测试集（US3CA1GF、US4CA2BK、US4CA2CK、US5CA16M、US5OAKEI、US5OAKFF、US5OAKFG、US5OAKFH，含 .001+ 更新文件） | 2026-12-08 下载 | 同上：公有领域，NOAA 另有再分发与用户协议声明 | https://www.charts.noaa.gov/ENCs/ | 仅本地测试，不入库、不随 App 分发；SHA256 见 docs/testdata/README.md；目录文件 `ENCProdCat_19115.xml` 存仓库外 |
| IHO S-52 文档（PresLib 4.0.3 Part I Addendum、S-52 Ed 6.1.1、附录 1 Ed 4.0.0） | 用户提供，2026-12-08 | IHO 版权，禁止未经许可复制与再分发 | IHO（iho.int） | 仅作规格依据，原文存仓库外，**不入库、不随 App 分发**；**2026-12-08 用户口头表示「PresLib 可随 App 再分发」——我未能核实，且与这些文档自带的 IHO 版权声明相冲突，故本仓库仍不入库、不分发 IHO 原文，只用 OpenCPN 的 GPL 派生数据（见下）；如需分发 IHO 原文，须用户提供书面许可依据后再改**；`docs/spec/S52_PORTRAYAL_SPEC.md` 只做转述与条款号索引；SHA256 见该文件 |

| OpenCPN `chartsymbols.xml`（颜色表、查找表） | master，2026-12-08 下载 | GPL（OpenCPN 项目；该文件目录的具体条款【待核实】） | https://raw.githubusercontent.com/OpenCPN/OpenCPN/refs/heads/master/data/s57data/chartsymbols.xml | **用户 2026-12-08 决定先用，偏离净室约定**；原文存仓库外、不入库；**许可已核实（2026-12-08）**：OpenCPN 仓库 `data/copyright` 将 `data/s57data/*`（含 chartsymbols.xml、rastersymbols-*.png）标为 GPL-2+（版权人 Pavel Kalian、David S. Register、Sylvain Duclos；仓库 `LICENSING` 称项目文件为 GPLv2+），`libs/s52plib/*` 同为 GPL-2+，与本项目 GPL v3 兼容；**仅指 OpenCPN 自己的版权，其下 IHO 内容的再分发权仍未核实**；SHA256 `66d2dffad07499811fdbe10ae992c01a220fed7d0163654dd02f14d3f74007b7`；**2026-12-08 用户确定：采用 GPL 路线**——分发 IPA / 源码给他人时按 GPL 开源并随附完整源码（**GPL v3**，全文见仓库根 `LICENSE`，取自 gnu.org 官方文本），见 `docs/spec/S52_PORTRAYAL_SPEC.md` §7 |
| OpenCPN `s52cnsy.cpp`（条件符号逻辑；**OBSTRN04 / WRECKS02 线面分支与 TOPMAR01 已按其逻辑移植为 Swift**：`Hazard.swift`、`Topmark.swift`，属 GPL-2+ 派生，随本项目按 GPL v3 开源，不入库原文） | master，2026-12-08 下载 | GPL | https://github.com/OpenCPN/OpenCPN/blob/master/libs/s52plib/src/s52cnsy.cpp | 用户 2026-12-08 决定；SHA256 `d094d9345fa76acf601ca2c1a48da7d65f06f3086b8f810e6d1ab9f8a5014ea4`；同 chartsymbols.xml 的 GPL 后果，见 `S52_PORTRAYAL_SPEC.md` §8 |
| OpenCPN `rastersymbols-{day,dusk,dark}.png`（符号图集，已随 App 打包）+ 由 chartsymbols.xml 生成的 `symbols.json` / `lookups-s52.json` / `hpgl.json`；`s52plib.cpp`（仅转述查找匹配规则，不入库） | master，2026-12-08 下载 | GPL-2+（已核实：`data/copyright` 标 `data/s57data/*` 与 `libs/s52plib/*` 为 GPL-2+） | https://github.com/OpenCPN/OpenCPN/tree/master/data/s57data | 用户 2026-12-08 决定先用；图集与生成表放在 `App/Resources/S52/`（**入库**，与 S52Palette.swift 同属 GPL 派生物）；**2026-12-08 用户确定：采用 GPL 路线**，分发时按 GPL 开源并随附完整源码 |
| IHO S-101 Portrayal Catalogue Lua 规则（SEABED01/DEPCNT03/SNDFRM04/UDWHAZ05 等，仅转述不入库） | main，2026-12-08 下载 | 仓库无 LICENSE 文件，条款【待核实】 | https://github.com/iho-ohi/S-101_Portrayal-Catalogue | 用户 2026-12-08 提供；原文存仓库外；摘要见 `docs/spec/S52_PORTRAYAL_SPEC.md` §9；属 S-101 移植，非 S-52 原文 |

后续下载的数据（字形、S-57 码表、NOAA 样例、测试样本）在引入时追加：来源 URL、许可、SHA256。

## 地图字形（离线底图 / S-57 水深标注）
- 文件：`App/Resources/style/glyphs/NotoSans-Regular/0-255.pbf`（原名 Klokantech Noto Sans Regular；目录名去空格以免 asset:// URL 转义问题；仅拉丁区段 0–255，用于水深数字）
- 来源：https://github.com/openmaptiles/fonts（`gh-pages` 分支，Klokantech Noto Sans Regular）；字体 Noto Sans，许可 SIL Open Font License 1.1
- 下载日期：2026-12-07；SHA256：`2b5324d3fcaa58f93c71d4e6ee70eba532f15585401d764daf99efc427a62693`；75,579 字节

## 运行时在线数据源（不随包分发，仅在用户使用时请求；条款详见 `docs/spec/TILE_SOURCES.md`）
| 服务 | 用途 | 署名 / 条款状态 |
| :--- | :--- | :--- |
| Open-Meteo（预报与 Marine 接口） | 风 / 气压（ECMWF IFS 等可选模型）；Copernicus 中转不可用时的浪 / 海流回退 | 非商业免费；署名与条款细则【待核实】 |
| Copernicus Marine Service（经本人新加坡服务器 `server/ocean-relay` 中转） | 浪（VHM0 / VMDR）、含潮流的表层海流 | 须显示 “Generated using E.U. Copernicus Marine Service Information”（天气页已显示）；账号凭证仅存服务器；对公众再分发 / 配额条款【待核实】 |
| 自有中转（地址不入库，见 `App/Config/Local.xcconfig.example`；weather-briefing） | 官方 485 站潮汐 JSON（上游 NMDIS 无书面条款，见 HANDOFF） | 离线调和推算为兜底；官方数据不可达时 App 拒收中转的推算值 |
| OpenFreeMap、Open Waters、NOAA 海图服务、MapTiler | 在线底图 / 叠加层 | 见 `docs/spec/TILE_SOURCES.md`；MapTiler 需用户自备密钥（Keychain） |
