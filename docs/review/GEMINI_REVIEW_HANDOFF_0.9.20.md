# Claude Code → Gemini 交接清单（0.9.20 复核与加固）

> 日期：2026-12-08｜基线：`8aadfa8`（合入 Gemini 24 项修复）｜审核端：Claude Code｜状态：修复已实现并验证，**未发布、未推送**

## 1. 结论
- Gemini 的 24 项修复主体可接受；其中 **#1（演示/回放隔离）与 #10（锚更）不完整**，本轮补齐。
- 另新发现并修复 C-01 ~ C-17（S1 3 / S2 6 / S3 若干）。**根因是架构层**：`ConnectionModel` 缺少统一运行模式闸门，所以跨模式污染反复出现。已引入 `PipelineMode { live, demo, replay }`（NaviCore）。
- 命名提醒：`ConnectionModel.isLive` 早已表示「链路状态」，新闸门叫 `pipelineMode` / `allowsLiveSideEffects`，勿混用。

## 2. Gemini 24 项复核回执
| 结论 | 编号 |
| :--- | :--- |
| 代码核实通过 | #2 #3 #4 #5 #6 #7 #8 #9 #11 #12 #13 #14 #15 #16 #17 #18 #19 #20 #21 #22 #24 |
| 不完整，已补修 | #1（C-01）、#10（C-03/C-04/C-05） |
| #23 BLE | 仅抽查恢复路径，**未全量复核**【待核实】 |
| 测试缺判别力 | `AuditFix0920Tests` 的 AISAssembler 用例已重写（C-17），并做过回滚变异验证 |

## 3. 新增缺陷与修复（C-xx）
| 编号 | 级 | 修复 |
| :--- | :-: | :--- |
| C-01 | S1 | `PipelineMode` 闸门：track / 航线 / 锚更 / ROT / OwnShipStore / lastOwnMMSI / 录制仅 live 执行；停演示 `resetPipeline()` |
| C-02 | S1 | `lastOwnMMSI` 回退仅 12 h 内（`OwnShipFallback`），否则「等 AIS 尺寸」；回退时附「未确认」提示；陈旧演示 MMSI（`412000001`）在非演示时忽略 |
| C-03 | S1 | `AnchorLossMonitor`（10 s 宽限）+ `BerthAlarm` 独立间歇音（520 Hz / 2 s），可确认静音，恢复自动复位 |
| C-04 | S2 | `anchorNote` 拆为 `anchorStartError`（一次性可关闭）与派生 `anchorDataLost` |
| C-05 | S2 | 锚更菜单「出链 ±10 m」，半径同步移动，`anchorScopeMeters` 持久化（20–400，默认 80） |
| C-06 | S2 | `ChartStore.replaceAtomically`（`replaceItemAt`） |
| C-07 | S2 | ZIP 上限收紧：海图 5000 条 / 单条 256 MB / 总 1 GB；航线 64 条 / 5 MB / 20 MB |
| C-08 | S2 | 日志导入与回放 100 MB 门禁；导入探测只读头 64 KB |
| C-09 | S2 | `TileProbe` 改 ephemeral 会话、`urlCache=nil` |
| C-10 | S3 | `removeCustom` 同步清 Keychain 密钥 |
| C-11 | S3 | `mapFrame` 低速缺 COG 按静止，不伪造 000° |
| C-12 | S3 | 三种传输 `AsyncStream` 改 `.bufferingNewest(4096)` |
| C-13 | S3 | DPT 拒负水深；HDM 走 `angle360` 有限性校验 |
| C-14 | S3 | relay `timed_lock`（超时 503，`RELAY_LOCK_TIMEOUT` 默认 30 s）；`RateLimiter.is_blocked` 不再写空键。**撤回部分原结论**：`_bad_auth` 本已有 max_keys 清理 |
| C-15 | — | **撤回**：`MBTiles` 已有范围守卫 |
| C-16 | S3 | `Recording` 的 ISO8601 格式化器移出逐行循环 |
| C-17 | S3 | AISAssembler 用例重写（只淘汰最旧、幸存者载荷完整、时间回拨丢分片） |

## 4. 验证结果
- `scripts/check.sh` 全绿：NaviCore **263** / S57Kit **27**（基线 254/27）/ App 模拟器构建 / `agent-doctor` 0 FAIL。
- relay pytest：本机无 pytest，`check.sh` 跳过；临时 venv（pytest + fastapi + numpy）下 **22 passed**。服务器部署前请在目标环境再跑。
- 模拟器实测（独立 `navi-emitter --scenario berthing --port 8888`，loopback）：演示不写 `ownships.json` / `track.json`；锚更启用失败提示常驻且可关；实船模式显示「等 AIS 尺寸」而非陈旧 200×32 m；锚更数据丢失横幅与确认可用；出链 +10 m 使半径 265→275；锚更单行布局完整可见；N-22 loopback 演示连通。
- **模拟器无法验证**：声音（520 Hz 提示音）、触感、12 h 过期分支（仅单测覆盖）。

## 5. 仍待核实 / 未做
1. MapLibre 3857 环境缓存是否会存含 `key=` 的 URL【待核实】。
2. N-46：98xxxxxxx 辅助船 MMSI，需对照标准原文。
3. BLE #23 全量复核。
4. 真机：后台、BLE、真实插头是否输出 VDO 类型 5/24、红光辨识。
5. 底部「登船横幅 + 锚更行」叠加在极端长文案下可能触及 tab bar（既有布局模式，非本轮引入）。

## 6. 下一阶段任务（含验收标准）
| 优先 | 任务 | 验收 |
| :-: | :--- | :--- |
| P1 | `NavPipeline` 下沉 NaviCore（统一 Live/Demo/Replay 状态机，以 `PipelineMode` 为接口原型） | `ConnectionModel` 不再直接判断模式；副作用闸门有 NaviCore 单测 |
| P1 | UDP 锁定发送方 IP（现绑 `INADDR_ANY`，同 Wi-Fi 设备可注入假船位） | 设置项默认开；非锁定源数据被丢弃并有计数；单测覆盖 |
| P2 | CPA 声音独立开关，默认关 | 关闭时 CPA 不响，视觉告警不变 |
| P2 | 流式回放（取代 100 MB 门禁下的整读） | 500 MB 日志内存峰值 < 100 MB |

## 7. 约束提醒
- 本轮修改**尚未发布**；`release.sh --confirm` 与 `--push` 须用户确认。
- 提交须带 `Agent: <端>` trailer；pre-commit 拦截时停手报告，禁 `--no-verify`。
- 跑 relay 测试需 venv：`pip install pytest fastapi numpy`。
