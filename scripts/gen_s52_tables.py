#!/usr/bin/env python3
"""从 OpenCPN `chartsymbols.xml` 生成 S-52 颜色表与查找表 JSON。

【来源与许可后果】输入文件来自 OpenCPN（GPL），经用户 2026-12-08 决定先用于个人自用，
偏离净室约定；输出同样属 GPL 派生数据，**不入库**（默认写到 build/s52/，已被 .gitignore 覆盖）。
分发 IPA / 源码给他人前，必须改用 IHO 原文派生数据或按 GPL 开源。详见
docs/spec/S52_PORTRAYAL_SPEC.md §7 与 THIRD_PARTY_NOTICES.md。

用法：scripts/gen_s52_tables.py <chartsymbols.xml> [输出目录] [--symbols <输出目录> <图集目录>] [--swift <S52Palette.swift 路径>]
      `--swift`：另外把三个主题的全部色名写成 Swift 常量表（数值为 S-52 色表条目，来自 OpenCPN 的 RGB 换算）。
输出：colors.json   {调色板: {色名: [r,g,b]}}
      lookups.json  [{id,name,type,table,disp_prio,radar_prio,attrs,instruction,display_cat,viewing_group}]
只做解析与结构校验，不做业务解释；校验失败返回非零。
"""
import json
import pathlib
import shutil
import sys
import xml.etree.ElementTree as ET

# 水深着色与水深点必需的色名（S-52 4.0.x，见 SPEC §9）；缺任一即失败。
REQUIRED = ["DEPIT", "DEPVS", "DEPMS", "DEPMD", "DEPDW", "DEPSC", "DEPCN", "SNDG1", "SNDG2", "CHBLK", "CHGRD", "CHBRN", "CSTLN"]
PALETTES = ["DAY_BRIGHT", "DAY_BLACKBACK", "DAY_WHITEBACK", "DUSK", "NIGHT"]
# App 主题 → 调色板；Swift 常量表只收这三套与下列色名（P2：水深面 / 等深线 / 水深点 / 陆地与海岸线）。
SWIFT_THEMES = [("day", "DAY_BRIGHT"), ("dusk", "DUSK"), ("night", "NIGHT")]


def write_swift(colors, path):
    lines = [
        "// 由 scripts/gen_s52_tables.py --swift 生成，勿手改。",
        "// 来源：OpenCPN chartsymbols.xml（GPL）的 S-52 色表条目；用户 2026-12-08 决定先用，仅个人自用。",
        "// 分发 IPA / 源码给他人前，必须改用 IHO 原文派生数据或按 GPL 开源，见 docs/spec/S52_PORTRAYAL_SPEC.md §7。",
        "import UIKit",
        "",
        "enum S52Palette {",
        "    /// 色名 → (r, g, b)，每个主题一张表（全部色名；静态常量，只构建一次）。",
    ]
    for name, table in SWIFT_THEMES:
        lines.append(f"    static let {name}: [String: (UInt8, UInt8, UInt8)] = [")
        for t in sorted(colors["DAY_BRIGHT"]):
            r, g, b = colors[table][t]
            lines.append(f'        "{t}": ({r}, {g}, {b}),')
        lines.append("    ]")
    lines += [
        "    static func rgb(_ theme: ThemeMode) -> [String: (UInt8, UInt8, UInt8)] {",
        "        switch theme { case .day: day; case .dusk: dusk; case .night: night }",
        "    }",
        "    static func color(_ token: String, _ theme: ThemeMode) -> UIColor {",
        "        let c = rgb(theme)[token] ?? (255, 0, 255)   // 缺色名用洋红，一眼可见",
        "        return UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)",
        "    }",
        "}",
        "",
    ]
    pathlib.Path(path).write_text("\n".join(lines))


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


def parse_symbols(root):
    """符号位图在 rastersymbols-*.png 里的位置（三张调色板图集布局相同）与枢轴点。"""
    out = {}
    for sym in root.find("symbols"):
        bm = sym.find("bitmap")
        name = (sym.findtext("name") or "").strip()
        if bm is None or not name:
            continue
        g, pv = bm.find("graphics-location"), bm.find("pivot")
        out[name] = {"x": int(g.attrib["x"]), "y": int(g.attrib["y"]),
                     "w": int(bm.attrib["width"]), "h": int(bm.attrib["height"]),
                     "px": int(pv.attrib["x"]), "py": int(pv.attrib["y"])}
    # 位图面图案（如 FOULAR01、CROSSX02）：图集里的一块方形，作为整幅平铺图，键为「AP|名」，不做枢轴补边
    pats = root.find("patterns")
    for it in (pats if pats is not None else []):
        bm = it.find("bitmap")
        name = (it.findtext("name") or "").strip()
        if bm is None or not name:
            continue
        g, pv = bm.find("graphics-location"), bm.find("pivot")
        out["AP|" + name] = {"x": int(g.attrib["x"]), "y": int(g.attrib["y"]),
                             "w": int(bm.attrib["width"]), "h": int(bm.attrib["height"]),
                             "px": int(pv.attrib["x"]), "py": int(pv.attrib["y"])}
    return out


def parse_hpgl(root):
    """复合线型（line-styles）与面图案（patterns）里的矢量定义（HPGL），App 运行时按调色板栅格化。
    尺寸 / 枢轴 / 间距单位为 0.01 mm；色名引用串 = 若干「1 字符笔号 + 5 字符色名」。"""
    def vec(it):
        v = it.find("vector")
        if v is None or not (it.findtext("HPGL") or "").strip():
            return None
        pv, og, ds = v.find("pivot"), v.find("origin"), v.find("distance")
        return {"h": it.findtext("HPGL").strip(), "w": int(v.attrib["width"]), "ht": int(v.attrib["height"]),
                "ox": int(og.attrib["x"]), "oy": int(og.attrib["y"]), "px": int(pv.attrib["x"]), "py": int(pv.attrib["y"]),
                "dmin": int(ds.attrib["min"]) if ds is not None else 0,
                "stag": (it.findtext("filltype") or "").strip() == "S",
                "col": (it.findtext("color-ref") or "").strip()}
    out = {"patterns": {}, "lines": {}}
    for tag, key in (("patterns", "patterns"), ("line-styles", "lines")):
        for it in root.find(tag):
            n, d = (it.findtext("name") or "").strip(), vec(it)
            if n and d:
                out[key][n] = d
    return out


def split_attr(a):
    """查找条目属性 = 6 字符缩写 + 值；值为空表示「须存在，任意值」，`?` 表示「须不存在」。"""
    return [a[:6], a[6:].strip()]


def all_lookups(rows):
    """查找表（点 / 线 / 面），按 OpenCPN 的排序：同一物标内属性多者优先，其次保持原序。
    点：Paper / Simplified；线：Lines；面：Symbolized / Plain。"""
    spec = {"paper": ("Point", "Paper"), "simplified": ("Point", "Simplified"),
            "lines": ("Line", "Lines"), "symbolized": ("Area", "Symbolized"), "plain": ("Area", "Plain")}
    out = {}
    for key, (typ, tab) in spec.items():
        per = {}
        for r in rows:
            if r["type"] == typ and r["table"].startswith(tab):
                per.setdefault(r["name"], []).append(r)
        out[key] = {n: [{"a": [split_attr(a) for a in e["attrs"]], "i": e["instruction"],
                         "c": e["display_cat"], "g": e["viewing_group"]}
                        for e in sorted(es, key=lambda e: (-len(e["attrs"]), e["id"]))]
                    for n, es in per.items()}
    return out


def write_symbols(root, rows, sheets, out_dir):
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "symbols.json").write_text(json.dumps(parse_symbols(root), separators=(",", ":")))
    (out_dir / "lookups-s52.json").write_text(json.dumps(all_lookups(rows), ensure_ascii=False, separators=(",", ":")))
    (out_dir / "hpgl.json").write_text(json.dumps(parse_hpgl(root), separators=(",", ":")))
    for t in ("day", "dusk", "dark"):
        src = sheets / f"rastersymbols-{t}.png"
        if not src.exists():
            raise SystemExit(f"缺图集：{src}")
        shutil.copyfile(src, out_dir / src.name)


def main():
    argv = sys.argv[1:]
    sym_out = sym_sheets = None
    if "--symbols" in argv:
        i = argv.index("--symbols")
        sym_out, sym_sheets = pathlib.Path(argv[i + 1]), pathlib.Path(argv[i + 2])
        del argv[i:i + 3]
    swift_out = None
    if "--swift" in argv:
        i = argv.index("--swift")
        swift_out = argv[i + 1] if i + 1 < len(argv) else None
        del argv[i:i + 2]
    if not argv or swift_out is None and "--swift" in sys.argv:
        print(__doc__)
        return 2
    src = pathlib.Path(argv[0])
    dst = pathlib.Path(argv[1] if len(argv) > 1 else "build/s52")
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
    if swift_out:
        write_swift(colors, swift_out)
        print(f"Swift 色表 → {swift_out}")
    if sym_out:
        write_symbols(root, lookups, sym_sheets, sym_out)
        print(f"符号表 + 点查找表 + 3 张图集 → {sym_out}/")
    print(f"OK：{len(colors)} 套调色板、{len(lookups)} 条查找 → {dst}/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
