# 变更日志

格式遵循 [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/)。由 `scripts/release.sh` 把 `[Unreleased]` 归档为版本段。

## [Unreleased]

### Added
- 潮汐页新增「官方 485 站」：经国家海洋信息中心潮汐网页接口查询当日逐时潮高与高低潮（未认证最多前后 7 天；无书面条款，经用户确认使用；网页接口无文档，可能随时变动，失败时回退同名离线站或过期缓存）
- 潮汐页新增「手动潮汐表」：抄录纸质潮汐表高低潮，相邻点半周期余弦插值、两端按日周期外推（近似，不含增减水）
- 潮高曲线支持长按后拖动读取任意时刻潮高（15 分钟吸附 + 触感反馈）；三种来源共用同一曲线 / 乘潮窗口 / UKC 逻辑
- 潮汐页移植 weather-briefing 的潮汐板块：任意日期查询（测站当地日）、农历 / 月相 / 巨·大·中·小潮汛提示与对照说明、全天潮高曲线上的乘潮窗口（UKC ≥ 要求值，需已核对水深基准）

### Added
- Open Waters 的 Seamap 与 Seascape 改为两个独立开关，可同时打开（至少保留一个）
- MapTiler 底图 8 项可选（Streets / Ocean / Satellite / Satellite with labels / Topo / Basic / Vector / Custom），密钥存 Keychain，点「保存」生效；未用真实密钥实测

### Removed
- 在线目录里的 `maptiler-sat` 栅格条目（由 MapTiler 底图取代）

### Changed
- 环境缓存上限默认值由 50 MB 改为 500 MB（只影响从未手动改过该项的安装；浏览过的瓦片自动缓存，不做批量预取）

### Added
- 「海图图层」页顶部新增底图选择（离线 / OpenFreeMap / Open Waters），不必再进设置页
- 内置底图样式新增 Open Waters Seamap（CC BY 4.0）与 Seascape（ODbL，水深）；设置页与署名栏常驻「不得用于航行」警告
- 在线目录新增 MapTiler 卫星影像（需自备密钥，条款未核对）

## [0.8.1] - 2026-12-06

### Added
- 设置页「试听告警声」：连响 3 声并显示发声结果与当前音量，用于上船前验证音量 / 静音键 / 中断
- 泊位线坐标输入兼容全角逗号、分号、全角空格（中文输入法下不再报「第 1 行无效」）

### Changed
- 靠泊模式下收起首屏免责声明卡，避免靠泊面板过高把读数顶出屏幕（「关于」页仍可查看）
- 后台断线 / 重连横幅（FMEA #7）：后台宽限到期断线后回前台，显示红色「正在重连，读数勿使用」，收到新数据后转绿色「已重连」并 6 秒后消失
- 数据链路延迟：每源固定延迟（设置页）、VDO UTC 秒戳估时龄、乱序旧数据保护（FMEA #6）

## [0.8.0] - 2026-12-06
- M2：碰撞几何与 CPA/TCPA 分级、AIS 目标库与系泊抑制、解析圆弧预测；海图本船/AIS 图层、AIS 目标页、昼暮夜主题（夜间全红）、单位设置、演示 +200 船；Natural Earth 离线底图（全球 50m + 中国周边 10m）；M3：瓦片 URL 模板展开（{z}{x}{y}{-y}{s}{q}{key}{bbox}）、HTTPS / GCJ-02 域名守卫、3395/3857 数学、内置目录（OSM、NOAA、天地图）、图层管理页与测试按钮、署名常显、密钥进 Keychain、自定义 User-Agent。

### Added
- M8：关于 / 免责声明页、前后台生命周期（后台宽限、回前台重连、常亮屏）、靠泊页低音量横幅、SPEC FMEA 验收记录
- M7 S-57：ISO 8211 解析与 S-57 装配（拒绝清单、拓扑拼环、GeoJSON）、ZIP 读取器（也用于 ZIP 封装的 RTZ/GPX）、电子海图管理页（导入 / 启停 / 安全水深）、S-52 风格分层渲染（深度分区、等深线、安全等深线、水深标注、危险圈）、超比例尺与「未更新」提示；离线底图字形（Noto Sans）
- M6 航线潮汐：GPX/RTZ 导入、激活航线 XTE/DTG/ETA 与告警、航线图层；37 港调和潮汐（与原引擎一致）、高低潮、UKC 估算（基准须核对）
- M5 引航终端：终端健康面板、校验和激增告警、源间位置 / 艏向交叉校验、ROT 零偏校核（四项收敛条件）与「终端级」判据、本船自动识别、GST 解码、专有语句厂商提示
- M4 余项：「本船」尺寸设置、END 线距离/速度评估、危险级告警声音与确认静音
- M4 靠泊：泊位线（固定水域侧、SIDE/END）、关键点距离与接近速度/夹角/σ、分级告警、轮廓预测、泊位库与 GPX 导出、10 Hz 靠泊仪表（AIS 级标注「未经实测标定」）
- M3：ArcGIS MapServer 切片方案自动配置、WMS GetMap 模板生成、环境缓存上限与清除；NOAA / OpenFreeMap 条款核对写入准入表
- M3 矢量样式切换：离线 / OpenFreeMap 三种在线样式，切换后重装自有图层，失败自动退回离线
- M3 MBTiles 导入：`MBTiles` 只读读取（含单测）、文件库、图层页导入入口，经拦截层离线显示
- M3 重投影：`Reproject`（3395 / ArcGIS 4326 → 3857 双线性重采样，纯 Swift，含单测）与 `TileInterceptor`（URLProtocol 拦截 MapLibre 瓦片请求）；DEBUG 启动参数 `-tileLayersJSON` 注入图层
- M1 数据链路：NMEA/AIS 解码（gpsd 黄金样本通过）、卡尔曼艏向/ROT、本船融合、TCP/UDP 传输、记录与回放、`navi-emitter` 场景发生器、App「数据源」页
- 初始化跨端项目契约 v1（创建端：claude-code）
- M0 骨架：NaviCore / S57Kit 两个 Swift 包、XcodeGen 工程、MapLibre 7.1.0 空壳（本地 style.json）、`build_ipa.sh` 无签名打包与自检、SPEC 初稿（含 FMEA）、`navi-ios-build` Runbook 技能
