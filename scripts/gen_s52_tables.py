#!/usr/bin/env python3
"""从 OpenCPN `chartsymbols.xml` 生成 S-52 颜色表与查找表 JSON。

【来源与许可后果】输入文件来自 OpenCPN（GPL），经用户 2026-12-08 决定先用于个人自用，
偏离净室约定；输出同样属 GPL 派生数据，**不入库**（默认写到 build/s52/，已被 .gitignore 覆盖）。
分发 IPA / 源码给他人前，必须改用 IHO 原文派生数据或按 GPL 开源。详见
docs/spec/S52_PORTRAYAL_SPEC.md §7 与 THIRD_PARTY_NOTICES.md。

用法：scripts/gen_s52_tables.py <chartsymbols.xml> [输出目录]
输出：colors.json   {调色板: {色名: [r,g,b]}}
      lookups.json  [{id,name,type,table,disp_prio,radar_prio,attrs,instruction,display_cat,viewing_group}]
只做解析与结构校验，不做业务解释；校验失败返回非零。
"""
import json
import pathlib
import sys
import xml.etree.ElementTree as ET

# 水深着色与水深点必需的色名（S-52 4.0.x，见 SPEC §9）；缺任一即失败。
REQUIRED = ["DEPIT", "DEPVS", "DEPMS", "DEPMD", "DEPDW", "DEPSC", "DEPCN", "SNDG1", "SNDG2", "CHBLK", "CHGRD", "CHBRN", "CSTLN"]
PALETTES = ["DAY_BRIGHT", "DAY_BLACKBACK", "DAY_WHITEBACK", "DUSK", "NIGHT"]


def parse_colors(root):
    out = {}
    for table in root.find("color-tables"):
        colors = {}
        for c in table:
            if "r" in c.attrib:  # 跳过首项 rastersymbols-*.png 的文件名占位
                colors[c.attrib["name"]] = [int(c.attrib[k]) for k in ("r", "g", "b")]
        out[table.attrib["name"]] = colors
    return out


def parse_lookups(root):
    rows = []
    for lk in root.find("lookups"):
        txt = lambda tag: (lk.findtext(tag) or "").strip()
        rows.append({
            "id": int(lk.attrib["id"]),
            "name": lk.attrib["name"],
            "type": txt("type"),
            "table": txt("table-name"),
            "disp_prio": txt("disp-prio"),
            "radar_prio": txt("radar-prio"),
            "attrs": [a.text.strip() for a in lk.findall("attrib-code") if a.text],
            "instruction": txt("instruction"),
            "display_cat": txt("display-cat"),
            "viewing_group": txt("comment"),
        })
    return rows


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    src = pathlib.Path(sys.argv[1])
    dst = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else "build/s52")
    root = ET.parse(src).getroot()
    colors, lookups = parse_colors(root), parse_lookups(root)

    errors = []
    for p in PALETTES:
        missing = [k for k in REQUIRED if k not in colors.get(p, {})]
        if missing:
            errors.append(f"{p} 缺色：{missing}")
    if len(lookups) < 1000:
        errors.append(f"查找表条目过少：{len(lookups)}")
    if not any(r["name"] == "DEPARE" and "CS(DEPARE" in r["instruction"] for r in lookups):
        errors.append("未找到 DEPARE 的 CS(DEPARE..) 查找条目")
    if errors:
        print("校验失败：\n  " + "\n  ".join(errors), file=sys.stderr)
        return 1

    dst.mkdir(parents=True, exist_ok=True)
    (dst / "colors.json").write_text(json.dumps(colors, ensure_ascii=False, indent=1))
    (dst / "lookups.json").write_text(json.dumps(lookups, ensure_ascii=False, indent=1))
    print(f"OK：{len(colors)} 套调色板、{len(lookups)} 条查找 → {dst}/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
