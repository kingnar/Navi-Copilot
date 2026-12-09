# Navi-Copilot · 项目协作契约（三端共享）

> 契约 v1｜项目 ID：`XA-wge6lw`｜创建端：claude-code｜创建日期：2026-12-06
> 本文件是本仓库**唯一事实源**，Claude Code / Codex / Antigravity 均自动加载；`CLAUDE.md` 只做指针，禁止在任何工具私有文件中承载规则。

## 1. 项目概览
- **目标**：自研 iOS 引航 / 辅助靠泊 App（领航助手；海图表达层采用 OpenCPN 的 GPL 数据，已于 2026-12-08 由用户确定走 GPL 路线，分发时须按 GPL 开源，见 `THIRD_PARTY_NOTICES.md`；其余模块仍按净室规格自研），接 AIS 引航插头与引航终端，含在线海图、靠泊仪表、航线潮汐、S-57；产出无签名 IPA，用户自行重签。完整方案见 `HANDOFF.md` 指向的计划与 `docs/spec/SPEC.md`。
- **技术栈**：Swift（iOS 27.0（已定稿））+ SwiftUI + MapLibre Native 7.1.0；XcodeGen；两个 SPM 包（NaviCore、S57Kit，Swift 6），App 壳 Swift 5 模式。
- **目录地图**：`App/` 应用壳 · `Packages/NaviCore` `Packages/S57Kit` 纯逻辑包 · `docs/spec/SPEC.md` 净室规格 · `scripts/` 命令契约（含 `build_ipa.sh`） · `.agents/skills/` 项目技能（三端共享，含 `navi-ios-build`） · `HANDOFF.md` 进行中状态 · `CHANGELOG.md` 发布记录

## 2. 接手协议（任何一端开新会话的前 3 步）
1. 读 `HANDOFF.md`（若存在）：继承「已锁定数据与约束」，从「下一步待办指令」第 1 步继续。
2. 运行 `~/.agents/bin/agent-doctor`（本机有时）与 `git status -sb && git log --oneline -5`；工作区有来源不明的未提交改动时先停手问我。
3. 运行 `scripts/check.sh`，基线为绿才动手；缺 `.venv` 或首次接手先跑 `scripts/setup.sh`（需联网）。

## 3. 命令契约（禁止自创替代命令）
| 用途 | 命令 | 说明 |
| :--- | :--- | :--- |
| 初始化 / 依赖 | `scripts/setup.sh` | 幂等；启用 `.githooks`；需联网 |
| 校验 | `scripts/check.sh` | 离线；编译 + 测试 + 契约体检，任一失败即非零 |
| 发布 | `scripts/release.sh --version X.Y.Z --agent <本端>` | 默认 dry-run；`--confirm` 才改 CHANGELOG/提交/打 tag/部署；`--push` 才推远端 |
| 部署 | `scripts/deploy.sh` | 可选；存在时由 release 调用，必须支持 `--dry-run` |

## 4. 发布流程
`scripts/check.sh` 全绿 → 在 `CHANGELOG.md` 的 `[Unreleased]` 记录变更 → `scripts/release.sh --version X.Y.Z`（dry-run）→ **向我展示结果并等待确认** → 追加 `--confirm`（需要推送再加 `--push`，推送同样须我确认）。

## 5. 红线
- 禁读、禁打印、禁提交 `.env*`（`.env.example` 除外）与任何密钥；新增配置项只在 `.env.example` 写占位。
- 禁止 `git commit --no-verify`、禁止改写已推送历史；每个提交信息末尾必须有 `Agent: <claude-code|codex|antigravity|human>` trailer（`.githooks/commit-msg` 强制）。
- `xa:allow-secret` 误报豁免只能由我本人添加；代理被 pre-commit 拦截时必须停手报告，禁止自行豁免或改用 `--no-verify`。
- 同一工作副本同一时间只允许一个工具写入；并行改造使用 `git worktree`。

## 6. 状态落盘（换工具或结束会话前必做）
- 进行中 → `HANDOFF.md`（纳入 git，按 `/handoff` 四栏）；已发布 → `CHANGELOG.md`；可复用项目经验 → 本文件 §7；可复用流程 → `.agents/skills/<名>/SKILL.md`。
- 禁止只存在工具私有记忆里（Claude auto-memory、Antigravity Knowledge/Artifacts、Codex 会话）。

## 7. 项目经验（`/learn` P2 写入此处）
- MapLibre iOS 7.1.0 的瓦片请求可被 `MLNNetworkConfiguration.sharedManager.sessionConfiguration` 里的自定义 `URLProtocol` 拦截（必须在创建首个 `MLNMapView` 前注册）；3395/4326 重投影与 MBTiles 都走 `App/Sources/Map/TileInterceptor.swift`（主机 `reproj.navi.invalid`）。
- 模拟器验收注入：DEBUG 构建读 `ProcessInfo.arguments` 的 `-tileLayersJSON '<JSON>'`；不要用 `UserDefaults.string(forKey:)` 读以 `[` 开头的启动参数（会被解析成数组而取不到）。`simctl defaults write` 与改容器 plist 都不可靠。
- 新增 App 源文件后必须重跑 `xcodegen generate --spec App/project.yml`，否则 xcodebuild 报「cannot find 类型」。
- 在线条款事实（2026-12-07）：OSM 禁离线 / 预取；OpenFreeMap 离线 ≤3000 瓦片、≤50 MB、≤4 并发、唯一 UA、用户逐次发起（MapLibre 公共 API 无法限并发，故未做离线包）；NOAA 海图公有领域但服务声明不适用于航行；天地图无官方条款依据。详见 `docs/spec/TILE_SOURCES.md`。
- S-57 实测事实（2026-12-07，NOAA 样例）：DR 前导的 fcl 位（字节 10–11）真实文件里是空格，解析须容错；DSSI 记录计数 NOGR 不含 NOMR，要素总数 = NOGR+NOMR+NOCR+NOLR；NOAA ENC 无 FACE 记录（NOFA=0），面几何全靠边拼环；MapLibre 7.1.0 的 symbol 图层在 `asset://` 字形缺失时静默不显示文字（无报错），字形目录名避免空格；GeoJSON 里 Polygon 要素也会被 line 图层描边，边界线须单独输出带标记属性的线要素再用 predicate 过滤。
- 模拟器验收：`simctl` 不能点文件选择器，导入类功能用「播种 Application Support + 缓存版本过期触发重建」验证；App 启动后须等界面加载完再点，否则点击落空。
- MapLibre Native 7.1.0 与新版样式规范的差异（2026-12-07，Open Waters Seamap 实测）：① 图层 `filter` 里出现 `["zoom"]`（含 step / `>=`）→ 该层解析失败且**静默丢弃**（日志无报错，只能用 `style.layer(withIdentifier:)` 查是否存在），改法是按阈值拆成 minzoom/maxzoom 级别段并代入常数；② `sprite` 若是数组只取第一个；③ `icon-overlap` / `text-overlap`（always/never）不识别，要转成 `*-allow-overlap` 布尔。补丁逻辑在 `App/Sources/Map/BaseStyle.swift` 的 `OpenWatersStyle`。排查方法：加载后遍历检查关键图层 id 是否存在。
- 官方 485 站潮汐与 UKC 基准门禁（2026-12-08 更新）：客户端已停用直连 NMDIS 网页抓取，统一走新加坡中转 `https://relay.example.com:8443/api/v1/tide/{ports,data}`（无需口令）+ 本地缓存 + 37 港调和回退；中转返回 `offline_harmonic` 仍须拒收。`TideSection` 用 `ukcDatumSignature`（`mode|station|chartID:SDAT`）在切港/切源/切图幅时自动复位，未更新 `.001+` 的图幅禁算 UKC。
- DEBUG 验收钩子：`-debugCamera "lat,lon,zoom"` 把镜头摆到指定位置；`-owSeascape YES` 等 Bool 参数要写 YES/NO 且 UserDefaults 持久值会覆盖默认，截图前先确认设置。
- Copernicus Marine（2026-12-07）：STAC 元数据公开，但 ARCO Zarr 数据块无凭证即 403，手机端不可直连（Zarr+blosc+临时凭证），故走服务器中转（`server/ocean-relay/`）；旧域名 `my.cmems-du.eu` 已被他人占用，勿用。海流选 merged-uv 的 utotal/vtotal（含潮流）；浪向 VMDR 为来向，流向为去向。
- ocean-relay 实测（2026-12-07）：venv 必须装 scipy（xarray `interp` 依赖，缺则报 ModuleNotFoundError 被包成「取数失败」）；`open_dataset` 是懒加载，逐点 `interp` 会逐点发请求（20 点 58 s），先 `sel(time).load()` 每时间片一次再内存插值降到 19 s；接口 `t` 是 Unix 秒（非 ISO）；App 中转请求超时设 90 s。登录凭证只由用户在服务器上自己输入。
- `scripts/build_ipa.sh` 版本号是位置参数（`build_ipa.sh 0.9.2`），写 `--version` 或不传会产出错名 IPA；`release.sh` 要求工作区干净才能 dry-run。
- 本船静态信息（2026-12-07）：VDO 一律不进 AIS 目标列表，但其类型 5 / 24 由 `AISTargetStore.ownStatic` 收；尺寸 / 吃水有效值只经 `OwnShipProfile.resolve` 取（自动 AIS → MMSI 缓存 → 手填 → 默认），**不要**把 AIS 值写回手填键（`dimBow` 等）覆盖用户输入。真实插头是否输出类型 5 / 24 未验证。
- 模拟器验收易踩坑：`scripts/check.sh` 构建到 `build/DD`，而 `launch` 用的 `build/DD-sim` 是另一目录，改完代码必须先 `xcodebuild … -derivedDataPath build/DD-sim build` 再 launch，否则看到的是旧包（本轮曾两次误看旧包）。
- 本船图形（2026-12-07）：刚体转动时「船体中心」速度与天线速度不同，矢量 / 弧线必须经 `ShipKinematics` 换算，不要拿天线速度直接画；MapLibre 的 Polygon 要素也会被 line 图层描边，本船船体线须单独输出线要素；弧线形状冻结 1 s 刷新而起点每帧跟随，否则弯曲线会抖；几何生成放 NaviCore `OwnShipGraphics`（可单测），App 只做坐标转换与图层样式。
- 磁航向、时基与回放红线（2026-12-08）：`HDM` 严禁进 `OwnShipFusion` 真艏向融合（仅监视页展示），`HDG` 仅在本句自带有效磁差时换算（禁复用陈旧磁差）；`ZDA` 与本机 UTC 偏差 >10 s 时停用 VDO 秒戳扣减；跨源位置/速度天线须经 `ShipKinematics.translateVelocity` 刚体折算；倍速回放须以 `RecordLine.monotonic` 物理时钟驱动，禁混用 `ContinuousClock` 与 `systemUptime`。
- 高频节流与 S-57 `DRGARE`（2026-12-08）：`ConnectionModel` 实时 NMEA 计数与原始语句须放 `@ObservationIgnored` 环形缓冲并 2 Hz 同步 UI，缓存 `FusionConfig` 与 UTC 格式化器，禁每句读 `UserDefaults`；S-57 水深着色须同时匹配 `DEPARE` 与 `DRGARE`（港区航道/港池为 `DRGARE`，漏配会空白），新增 GeoJSON 属性须递增 `ChartStore.cacheVersion`（当前 v4）。
- 脚本与模拟器验收避坑（2026-12-08）：macOS 默认 Bash 3.2 中 `$VAR（` 紧跟中文全角括号会被解析为未定义变量，须写 `${VAR}（`；iOS 27 SF Symbols 无 `anchor.circle`（显示空白），须改用通用符号（如 `pin.circle`）；启动新模拟器截屏前须先 `xcrun simctl bootstatus <UDID> -b` 等待开机就绪。

- 回放生命周期（2026-12-08）：回放停止 / 结束 / 断开必须 `resetPipeline()` 清融合与目标库，且融合新鲜度须拒绝负时龄（>1 s 的「未来」时间戳）；否则时基切回本机时钟后，日志时基数据会被当作新鲜。
- 告警与「无效」呈现（2026-12-08 审核）：告警评估必须由 App 服务（`BerthMonitor`）驱动，不能挂在 SwiftUI 视图 `.task`（离页即停）；输入失效 / 数据过期一律走「数据丢失 / 未评估」，禁止回落到 `.ok` / `.receding`；`Swift Testing` 的 `#expect` 不能包 mutating 调用，先赋给局部变量；`sed -i` 在 macOS 要写 `sed -i ''`；Swift 行内 `//` 注释别写在同行闭合花括号之前。
- 发布链：`MARKETING_VERSION` 必须随发布更新，`build_ipa.sh <X.Y.Z>` 通过 xcodebuild 变量注入并 `plutil` 自检，否则 IPA 内版本与录制文件头会停在旧版；中转服务鉴权一律 fail-closed。
- 0.9.20 交叉审核经验（2026-12-08）：演示船与回放必须彻底隔离持久化副作用（禁写 `OwnShipStore` / `track.json` / 实船航线与锚更确认）；`mapFrame` 本船运动门禁必须与 `AISTarget.motion` 对齐并过滤 `.aton`/`.baseStation`；`TileLayerStore` 栅格底图须插入 `s57-anchor` 下方防压盖 S-57；`TileInterceptor` 须禁 `urlCache` 防明文落盘含密钥 URL；`ISO8211` 仅允许前项命中 `0x1F` 后的单次末尾空 `.text(nil)`。
- 模式闸门与模拟器验收（2026-12-08）：持久化 / 告警副作用一律经 `ConnectionModel.allowsLiveSideEffects`（`PipelineMode.live`）门控，`isLive` 已表示链路状态勿复用；模拟器容器里残留的旧 `ownships.json` 会让实船模式沿用陈旧尺寸，验收前先清；底部横幅 + 锚更行叠加易顶到 tab bar，新增控件优先收进同行菜单；独立 `navi-emitter` 的静态 VDO 只在 tick 5 发送，须在启动后约 5 s 内连接。
