# 第三方黄金样本

期望值全部来自样本作者，不依赖本项目的任何编码器（审 P11）。

| 文件 | 来源 | 许可 | SHA256 |
| :--- | :--- | :--- | :--- |
| gpsd/ais-18-27.log(.chk) | gpsd 仓库 `test/daemon/`（https://gitlab.com/gpsd/gpsd） | BSD-2-Clause | log `f742df75…d3bb`；chk `ef0bf477…ccdf` |
| gpsd/ais-nmea.log(.chk) | 同上 | BSD-2-Clause | log `ac2d9f36…dd197`；chk `089ac9ed…a0e5` |
| gpsd/sample.aivdm(.chk) | gpsd 仓库 `test/`（原始来自 Kurt Schwehr、AISHub 等） | BSD-2-Clause | `da26c770…d242`；chk `7bc58e4b…df3c` |

用法：`.chk` 文件是「语句行 + gpsd 解码出的 JSON 行」交替；测试把语句喂进解码器，再逐字段比对紧随的 JSON（原始整数，`scaled:false`）。
当前已覆盖报文类型：1、3、5、18、24、27（`sample.aivdm` 暂未使用，其 `.chk` 为汇总格式）。
