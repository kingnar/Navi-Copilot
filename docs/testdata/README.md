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

注意（2026-12-08）：`US5CA13M` 已不在 NOAA 当日目录里，上表只是历史样例；`US5MA22M.000` 仅 5.6 KB，只作边界单测。

## S-57 跨使用带 + 更新文件样例（2026-12-08，旧金山湾）
用于 P1 的 `.001+` 更新器与 `INTU 3→4→5` 拼图验收。取法：

```bash
cd docs/testdata/s57
for c in US3CA1GF US4CA2BK US4CA2CK US5CA16M US5OAKEI US5OAKFF US5OAKFG US5OAKFH; do
  curl -sSL -o $c.zip https://www.charts.noaa.gov/ENCs/$c.zip && unzip -oj -q $c.zip "ENC_ROOT/$c/*" && rm $c.zip
done
rm -f *.TXT
shasum -a 256 US3CA1GF.0* US4CA2*.0* US5CA16M.0* US5OAK*.0*
```

NOAA 每周更新，SHA256 会变；变了先核对再更新表。

| 文件 | SHA256（2026-12-08） |
| :--- | :--- |
| US3CA1GF.000 | a0e226db54294ead82413c7ba79a8b9efca4e7f863e495a91b715053c54de055 |
| US4CA2BK.000 | 2138fe83dd96f08fbab2f17e5f07c0265a8caa206f872d1995285820b762125d |
| US4CA2BK.001 | a31e12d07b104aca37c248aaac9ffb95928df17dc1e8469969d1fc60d26a9343 |
| US4CA2CK.000 | 4a04359dd68066fa0c1d628bf042e7b3fafc6554228ba2d8f172751aeece2810 |
| US4CA2CK.001 | 04a561f2c100e155ca8492d8468fe697da2434904e6330aa9bc8dc1dc93b5dab |
| US4CA2CK.002 | bd1d96ff2046b61c0bfbcfb1b20a540a98152d9e6bc53c9ab2ff15319df0843d |
| US5CA16M.000 | 93ff36581899eccfc66450bc1c2b9fa34d717f3192ce31200a20fe1441c93349 |
| US5CA16M.001 | c916e9568986878611d0e9c46f4e79e17fcf4939b80629389cc69972a655b2cb |
| US5OAKEI.000 | e709349ecca7047d07e38e8a0ef5aff770ac4af0f7ed6c3e0df0985b01142284 |
| US5OAKFF.000 | 0b21a1ae308395ce2777b1194711200cb4f45f9be19f3a05ad29a5bf6dafb80c |
| US5OAKFF.001 | 731fd79201376481b4c8855c012d1eab297e93e756274959302a019ba01099c1 |
| US5OAKFF.002 | 40516c4e84704446251a77cbf15e3d260fecb355d3bfaf58b339e12830c4925c |
| US5OAKFF.003 | 396782d6cf2abcaf28ebc442cdde36418a2750aba53ece8dfb23637467855166 |
| US5OAKFG.000 | b006285a3327d110ddd905bf15b8d8da1a04777390b9fcc58092a18ab14199a3 |
| US5OAKFG.001 | 86e628ba8a773726380cdbfa5414cc254d8ade8914d05bf533f23a79e47d9d72 |
| US5OAKFG.002 | 22156b4f81f9c55b77a5f1409ab8234bedb81cae9e3c890509d2f85b1cce2035 |
| US5OAKFH.000 | 441217045f1ca899ad6b12b70a499b26af8e293651306a5bcd5b1e7de3dc1f7e |
| US5OAKFH.001 | e054b452d5f3abb3558bde51e2a94525dcc7e1b95789faed2d44738abff706c7 |

这些文件当前没有被任何测试引用；S57Kit 现有测试仍只读上面三幅旧样例。

## 固定视口对比集（C 批）
`docs/testdata/viewports.tsv` 列出固定视口（名称 / 纬度 / 经度 / 缩放 / 说明）；`scripts/shoot_viewports.sh <模拟器UDID> [输出目录]` 逐个启动 App 并截屏到 `build/viewports/`（需先把上面的图幅播种到模拟器容器 `Library/Application Support/Charts/` 并写 `index.json`，`cacheVersion: 0` 触发重建）。NOAA ENC Online 的同视口截图需人工补；IHO S-64 测试数据集的可得性与许可【待核实】，暂未接入。
