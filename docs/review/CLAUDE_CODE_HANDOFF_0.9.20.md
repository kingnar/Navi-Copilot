# 领航助手（Navi-Copilot）交叉审核与修复交接清单 —— 交给 Claude Code（0.9.20）

> 审核基线：`main@cf18d07`（`v0.9.19`，build 39）｜交付目标：`0.9.20`（build 40，当前在工作区未提交）｜审核方：Gemini（首席架构师 / 算法推演 / 安全研究 / 界面设计四重定位）｜截至 2026-12-08

---

## 1. 总结与核心结论

对 `v0.9.19` 及 [GEMINI_REVIEW_HANDOFF_0.9.19.md](file:///Users/jamieyeoh/Developer/Navi-Copilot/docs/review/GEMINI_REVIEW_HANDOFF_0.9.19.md) 逐项交叉复核后，确认 `0.9.19` 的纯逻辑包分层、物理时钟主干与大部分单点修复扎实，但存在 **24 项确凿缺陷（S0 3 项｜S1 13 项｜S2 8 项）**，且含若干 `0.9.19` 修复引入的回归（如 `N-55` 把 AtoN 航标混入未评估船舶列表、演示/回放污染实船 MMSI 缓存与轨迹、`N-41` 后 `mapFrame` 仍伪造 `000°`、STS 目标丢失不走 `dataLost`、`N-28` 仍可被 1 字节放大 1024 倍、`N-68` 栅格底图压盖 S-57 确证等）。

**本轮已全部闭环修复上述 24 项**，并同步补充了 `NaviCore`（`AuditFix0920Tests`）、`S57Kit`（`MaliciousS57Tests`）与 `ocean-relay` 回归用例。

---

## 2. 对 `0.9.19` §5「本轮已修」复核回执

| 原编号 | 复核结论 | 说明 |
| :--- | :--- | :--- |
| `N-53/54/59` | ⚠️ 部分失守 → **已补全（#3）** | 原修法仅看本船 `ev.input != nil`，STS 目标过期/丢失时误作 `.ok` 静音；已补 `ev.stsIssue == nil` 判定 |
| `N-01` | ⚠️ 几何与隔离缺陷 → **已修（#10）** | 默认半径原用 `length + 80` 对前驾驶台船只产生 `toStern` 盲区，已按参考天线物理几何改为 `toBow + 80 + 35`；回放隔离走锚、断流不复位、警告条可关 |
| `N-57/15` | ✅ 验证通过 | `MainActor.assumeIsolated` 在后台过期回调中同步断线并 `endBackgroundTask` 安全 |
| `N-35/36/37/55/62` | ❌ 回归/漏修 → **已修（#2, #4, #18）** | 已修本船 `mapFrame` 伪造 `000°`；过滤 `.aton`/`.baseStation` 避免双图标与霸屏「仅风险」；补齐 `mmsi` 确定性排序 |
| `N-56/61/63/64/58` | ⚠️ 两处遗漏 → **已修（#19, #20）** | 补齐 iPad 旋转重建地图保存/恢复镜头；点击测距 `cursorCoord` 要求 `position.fresh` |
| `N-38/39/42/43/44` | ⚠️ 四处漏口 → **已修（#9）** | `THS` 仅放行 `A`/缺省；NMEA 角度/速度/ROT 有限性与定义域校验；`AISLongRange` 补 `inRange`；`LineFramer` 保留闭合 Tag Block |
| `N-45` | ⚠️ 两处缺陷 → **已修（#16）** | `ConnectionModel` 传入 `at: t` 绑定管线时钟；`AISAssembler` 满额只淘汰最旧单条 |
| `N-40/51/60` | ❌ 门禁绕过 → **已修（#6）** | `TideSection` 收紧 `fallbackStation` 并绑定实际曲线签名使回退自动重置 `datumOK`；接入 `12 kn` 提示；`squatSpeed` 去 `?? 0` |
| `N-41/49` | ⚠️ 上下游脱节 → **已修（#2）** | `OwnShipFusion` 空速度不再写入 `velocities` 屏蔽 `posOLS` |
| `N-02~06/28` | ❌ 放大与崩溃漏口 → **已修（#7, #8）** | `ISO8211` 仅允许前项命中 `0x1F` 后的单次末尾空 `.text(nil)` 阻断 1024 倍放大；`Dataset` 过滤越界 WGS-84 坐标与空白版次 |
| `N-07/08/09/11` | ⚠️ 四处边界 → **已修（#8, #15）** | `ChartStore` 仅在 `cacheVersion` 未升级时隔离 `.rebuilding`；解析软失败标隔离防启动死循环；MultiPolygon 全外环入 `bbox` |
| `N-10` | ⚠️ 小缺陷 → **已修（#22）** | `RouteStore.save()` 改为返回 `Bool` 避免连续失败时覆盖错误提示 |
| `N-13/25` | ⚠️ 安全绕过 → **已修（#13）** | `ocean-relay` 仅信 `TRUSTED_PROXIES` 的 `X-Forwarded-For`；`_bad_auth.is_blocked` 置于口令校验前；支持跨 180° 日界线子框取数 |
| `N-14` | ⚠️ 竞态丢包 → **已修（#11）** | `TCPSource` 握手期间出站载荷入队 `.ready` 冲刷；授权后补 `scheduleStaticRetry()`；`SourcesView` 文案区分开关状态 |
| `N-12/30` | ⚠️ 小瑕疵 → **已修（#24）** | `build_ipa.sh` 严格提取数字 `CURRENT_PROJECT_VERSION`；版本推进至 `0.9.20` (40) |
| `N-16/17/18/22/24/26/71` | ❌ 致命污染 → **已修（#1, #17, #21）** | 隔离演示船与回放对 `OwnShipStore`/`track.json`/航线/声音的副作用；`profileCache` 联动 `UserDefaults` 刷新并校验手填尺寸吃水；`TileInterceptor` 禁 `urlCache` |

---

## 3. 本轮已修 24 项问题清单（位置与验证）

| 编号 | 严重度 | 类别 | 核心位置 | 修复摘要 |
| :--- | :---: | :--- | :--- | :--- |
| **#1** | S0 | 跨模式污染 | `ConnectionModel.swift:853`, `AppCoordinator.swift:55-65` | `demoRunning`/`replaying` 禁写 `OwnShipStore` 与 `track.json`，回放禁跑航线/走锚/ROT |
| **#2** | S0 | 航行算法 | `ConnectionModel.swift:710-750`, `OwnShipFusion.swift:346` | 缺 SOG 或在航缺 COG 时 `ownMotion = nil`；空速度不占位阻断 `posOLS` |
| **#3** | S0 | 靠泊告警 | `BerthMonitor.swift:6,39,74` | `dataValid` 纳入 `ev.stsIssue == nil`，STS 目标失效走 `dataLost` |
| **#4** | S1 | 目标分类 | `ConnectionModel.swift:717` | `rows` 仅保留 `.vessel`/`.sarAircraft`，排除 `.aton`/`.baseStation` |
| **#5** | S1 | 传输连接 | `ConnectionModel.swift:35-38,337,345`, `OwnShipQuickSheet.swift:48` | `useUDP` 改为计算属性 `transportKind == .udp` |
| **#6** | S1 | 潮汐/UKC | `TideSection.swift:55-68,215-240,315` | 回退曲线重置 `datumOK`、精确站名匹配、接入 `12 kn` 警告、去 `?? 0` |
| **#7** | S1 | S-57 安全 | `ISO8211.swift:109-165` | 追踪 `hitDelimiter` 阻断 `(1024A)` 末尾空 `.text(nil)` 1024× 放大 |
| **#8** | S1 | S-57 安全 | `Dataset.swift:86,138-185`, `ChartStore.swift:175,245` | 过滤越界 WGS-84 坐标、全外环入 `bbox`、版次裁剪空白 |
| **#9** | S1 | NMEA/AIS | `LineFramer.swift:18-22`, `StandardSentences.swift`, `AISMessage.swift:115` | 保留 Tag Block；`THS` 白名单；有限性/范围校验；Type 27 `inRange` |
| **#10** | S1 | 锚更几何 | `ContentView.swift:161,177,381`, `BerthAlarm.swift:75-95` | 半径 `toBow + 80 + 35`；回放隔离；断流不静音；黄色提示可关闭 |
| **#11** | S1 | 主动查询 | `TCPSource.swift:26-96`, `ConnectionModel.swift:235`, `SourcesView.swift` | 握手期间出站队列化；授权补 `scheduleStaticRetry()`；状态文案对齐 |
| **#12** | S1 | 图层遮挡 | `MapController.swift:210,275`, `TileLayerStore.swift:118` | 拆出 `raster-base-anchor`，栅格底图插 `s57-anchor` 下方（修 `N-68`） |
| **#13** | S1 | 服务端安全 | `ocean-relay/app.py`, `ocean_core.py`, `test_core.py` | 可信代理白名单、`is_blocked` 前置防爆破、跨 180° 日界线环形跨度与分框取数 |
| **#14** | S1 | 回放时钟 | `ReplayEngine.swift:180-196` | 长间隔睡眠按 ≤ 0.1 s 分步同步推进 `simulatedTime` |
| **#15** | S1 | 海图隔离 | `ChartStore.swift:65-80,185-210` | 仅未升级图幅触发隔离；软失败标隔离防启动死循环；清理 `.import-`/`.rebuild-` |
| **#16** | S1 | AIS 组包 | `ConnectionModel.swift:667`, `AISAssembler.swift:22-40` | 传入 `at: t`；满 32 条仅淘汰最旧单条 |
| **#17** | S2 | 本船配置 | `ConnectionModel.swift:175,895`, `OwnShipProfile.swift:94-150` | `prefsRevision` 联动失效；手填零尺寸/零吃水拦截 |
| **#18** | S2 | 目标列表 | `ConnectionModel.swift:720-735` | `rows` 排序增加 `mmsi` 确定性平局决胜键 |
| **#19** | S2 | 地图生命周期 | `MapController.swift:85,101,250` | `savedCamera` 在重建地图时无缝恢复镜头；`detach` 取消 `styleTask` |
| **#20** | S2 | 界面细节 | `ContentView.swift:333` | 点击测距要求 `position.fresh == true` |
| **#21** | S2 | 缓存/ID | `TileInterceptor.swift:25,76,92`, `LayersView.swift:165` | 禁 `urlCache` 防明文落盘含密钥 URL；自定义源 UUID 化 |
| **#22** | S2 | 航线/静态 | `RouteStore.swift:58,83`, `ConnectionModel.swift:928` | `save() -> Bool`；`adoptOwnCandidate` 保留全部静态字段 |
| **#23** | S2 | BLE 恢复 | `BLEPilotSource.swift:33,85,130` | 扫描意图门控与 `retrievePeripherals` 恢复连接 |
| **#24** | S2 | 发布链 | `scripts/build_ipa.sh:9`, `App/project.yml:15` | 稳健提取纯数字 `BUILD_NO`；版本推进至 `0.9.20` (40) |

---

## 4. `0.9.19` §6 待核实项最新裁定

1. **N-68（栅格底图压盖 S-57）**：已由代码 100% 确证并在 **#12** 修复。
2. **MapLibre 缓存是否明文保存 `tk=` URL**：
   - 3395/4326 重投影层原走 `TileInterceptor.session`（默认 `NSURLCache`）会写入 `Cache.db`，**#21** 已禁用 `urlCache`。
   - 3857 直连层由 MapLibre Native C++ 环境缓存索引（受沙盒设备加密保护）；若需绝对零落盘，后续可将含 `{key}` 源统一走 `TileInterceptor` 内存转发。
3. **N-22（演示船 `.loopback` 可用性）**：`EmitterServer` 与 `TCPSource` 参数自洽，待模拟器实测确认。
4. **N-46（AIS 24B 辅助船 `98xxxxxxx`）**：按 ITU-R M.1371，`98` 开头子船 Part B 复用为母船 MMSI；需核对标准原文 bit 偏移后再专项实现，本轮未盲改。

---

## 5. 下一阶段架构演进与验收清单（交给 Claude Code）

### 架构演进优先级（评估后建议）
1. **P1 — `NavPipeline` 下沉 `NaviCore`（强烈建议）**：将帧化 → 解码 → 融合 → 目标库 → 靠泊/锚更评估收拢为纯值状态机，入口强制显式区分 `PipelineMode { case live, demo, replay }`，根治跨模式污染并让告警状态机直接在 `swift test` 回归。
2. **P2 — `LogLibrary.importFile` 增加文件体积门禁（建议 100 MB）**，随后再演进为流式回放。
3. **P3 — CPA 声音告警保持克制**：必须独立开关（默认关）、按 `MMSI` 锁存确认并在 `berthMode` 下抑制伴航拖轮（Type 50/52）。

### 模拟器 / 实机待验项（获批模拟器后执行）
1. 运行 `xcodebuild -project App/NaviCopilot.xcodeproj -scheme NaviCopilot -configuration Debug -destination 'platform=iOS Simulator,name=...' -derivedDataPath build/DD-sim build` 并启动验证：
   - 演示船跑 10 s 断开后切普通连接，核对本船胶囊不残留 `200×32 m` 且 `track.json` 无演示点。
   - 导入 S-57 + 开启不透明栅格底图，确认 S-57 水深与航标可见。
   - iPad 横竖屏旋转切换左右分栏，确认镜头与缩放不跳回 `(31.2, 121.5)` Zoom 14 且 FPS 不翻倍。
   - 靠泊页切 Tab 不断告警、STS 目标断流触发 `dataLost`、首连非回环 TCP 弹窗选允许正常下发 `$ECAIQ`。
2. 服务器部署 `ocean-relay` 前确认已设 `RELAY_TOKEN` 并跑通 `pytest`。
3. 验收通过后执行 `scripts/release.sh --version 0.9.20 --agent claude-code`（dry-run → 用户确认 `--confirm`）及 `scripts/build_ipa.sh 0.9.20` 核对包内 `CFBundleShortVersionString == 0.9.20`。
