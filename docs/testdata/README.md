# 第三方黄金样本

期望值全部来自样本作者，不依赖本项目的任何编码器（审 P11）。

| 文件 | 来源 | 许可 | SHA256 |
| :--- | :--- | :--- | :--- |
| gpsd/ais-18-27.log(.chk) | gpsd 仓库 `test/daemon/`（https://gitlab.com/gpsd/gpsd） | BSD-2-Clause | log `f742df75…d3bb`；chk `ef0bf477…ccdf` |
| gpsd/ais-nmea.log(.chk) | 同上 | BSD-2-Clause | log `ac2d9f36…dd197`；chk `089ac9ed…a0e5` |
| gpsd/sample.aivdm(.chk) | gpsd 仓库 `test/`（原始来自 Kurt Schwehr、AISHub 等） | BSD-2-Clause | `da26c770…d242`；chk `7bc58e4b…df3c` |

用法：`.chk` 文件是「语句行 + gpsd 解码出的 JSON 行」交替；测试把语句喂进解码器，再逐字段比对紧随的 JSON（原始整数，`scaled:false`）。
当前已覆盖报文类型：1、3、5、18、24、27（`sample.aivdm` 暂未使用，其 `.chk` 为汇总格式）。

## S-57 样例（NOAA ENC，不入库）
NOAA 对 ENC 复制到其他服务器 / 再分发附带条件（须原样保留 CATALOG.031 / README.TXT / 用户协议并展示声明），故 `docs/testdata/s57/*.000` 已 `.gitignore`，不提交。S57Kit 的真实图幅测试在文件缺失时自动跳过。取法（2026-12-07 验证可下载）：

```bash
cd docs/testdata/s57
for c in US5MA22M US5CA13M US5MA1AM; do curl -sSLO https://charts.noaa.gov/ENCs/$c.zip && unzip -oj -q $c.zip "ENC_ROOT/$c/$c.000"; done
shasum -a 256 *.000   # 应与下表一致（NOAA 更新后会变，变了先核对再更新表）
```

| 文件 | SHA256（2026-12-07） |
| :--- | :--- |
| US5MA22M.000 | efbcc98ea5a46e7630b12a9336bee5399b7a9f0fafdd523a5b3ba1152f7893ab |
| US5CA13M.000 | 4a8a48919e8f7915dd6ab623324c11a29edab63af674cab967804877cb79c887 |
| US5MA1AM.000 | bf64bdda859b7eef724d55767f109058e21673668fc06688f7565c2448b9263a |
