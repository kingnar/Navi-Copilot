#!/usr/bin/env python3
"""由 Natural Earth 陆地 GeoJSON 生成 App 内置离线底图（纯标准库，可重复运行）。
用法：scripts/prep_basemap.py <ne_50m_land.geojson> <ne_10m_land.geojson> <输出目录>
- land50.geojson：全球 50m，坐标保留 4 位小数。
- land10_cn.geojson：10m 用矩形裁剪到中国周边（经 105–135°E，纬 15–45°N），保留 4 位小数。
裁剪只切陆地内部的边，因此 50m 全球层垫底时，裁剪边在同色填充下不可见。"""
import json, sys

BBOX = (105.0, 15.0, 135.0, 45.0)  # minlon, minlat, maxlon, maxlat

def clip_ring(ring, bbox):
    def clip(pts, inside, inter):
        out = []
        for i, cur in enumerate(pts):
            prev = pts[i - 1]
            if inside(cur):
                if not inside(prev): out.append(inter(prev, cur))
                out.append(cur)
            elif inside(prev):
                out.append(inter(prev, cur))
        return out
    x0, y0, x1, y1 = bbox
    def ix(x):  # 与竖线 x 的交点
        return lambda a, b: (x, a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0]))
    def iy(y):
        return lambda a, b: (a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]), y)
    pts = ring[:-1] if ring[0] == ring[-1] else ring[:]
    for inside, inter in [(lambda p: p[0] >= x0, ix(x0)), (lambda p: p[0] <= x1, ix(x1)),
                          (lambda p: p[1] >= y0, iy(y0)), (lambda p: p[1] <= y1, iy(y1))]:
        if not pts: return []
        pts = clip(pts, inside, inter)
    return pts + [pts[0]] if len(pts) >= 3 else []

def polys(geom):
    return [geom["coordinates"]] if geom["type"] == "Polygon" else geom["coordinates"]

def rnd(ring): return [[round(x, 4), round(y, 4)] for x, y in ring]

def build(src, bbox=None):
    feats = []
    for f in json.load(open(src))["features"]:
        out = []
        for poly in polys(f["geometry"]):
            rings = []
            for k, r in enumerate(poly):
                cr = clip_ring([tuple(p[:2]) for p in r], bbox) if bbox else [tuple(p[:2]) for p in r]
                if cr: rings.append(rnd(cr))
                elif k == 0: break          # 外环被裁没，整个多边形丢弃
            if rings and len(rings[0]) >= 4: out.append(rings)
        if out: feats.append({"type": "Feature", "properties": {}, "geometry": {"type": "MultiPolygon", "coordinates": out}})
    return {"type": "FeatureCollection", "features": feats}

if __name__ == "__main__":
    s50, s10, out = sys.argv[1:4]
    for name, src, bb in [("land50", s50, None), ("land10_cn", s10, BBOX)]:
        data = build(src, bb)
        with open(f"{out}/{name}.geojson", "w") as fh: json.dump(data, fh, separators=(",", ":"))
        print(name, len(data["features"]), "features")
