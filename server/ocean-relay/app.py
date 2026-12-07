"""Navi-Copilot 的 Copernicus Marine 中转：只暴露「点 + 时刻 → 浪高 / 浪向 / 流速 / 流向」。

账号只存在于服务器（copernicusmarine login 写入运行用户的凭据文件），不进代码、不进日志、不返回给客户端。
"""
from __future__ import annotations

import logging
import threading
import time

from fastapi import FastAPI, HTTPException, Query

import ocean_core as oc

log = logging.getLogger("ocean-relay")
app = FastAPI(title="ocean-relay", docs_url=None, redoc_url=None, openapi_url=None)
_cache = oc.TTLCache()
_limit = oc.RateLimiter(60)
_lock = threading.Lock()   # 工具箱 / xarray 取数串行，避免并发打爆内存
ATTRIBUTION = "Generated using E.U. Copernicus Marine Service Information"


def _open(dataset_id: str, variables: list[str], bbox: tuple[float, float, float, float], t0: float, t1: float):
    import copernicusmarine as cm
    from datetime import datetime, timezone
    iso = lambda x: datetime.fromtimestamp(x, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")
    return cm.open_dataset(
        dataset_id=dataset_id, variables=variables,
        minimum_longitude=bbox[0], maximum_longitude=bbox[1],
        minimum_latitude=bbox[2], maximum_latitude=bbox[3],
        start_datetime=iso(t0), end_datetime=iso(t1),
    )


def sample_dataset(dataset_id: str, variables: list[str], pts: list[tuple[float, float, float]]) -> list[dict[str, float | None]]:
    """逐点取值（双线性插值；陆地 / 近岸缺值时退回 0.1° 内最近格点）。"""
    import numpy as np
    import xarray as xr
    pad = 0.3
    lats = [p[0] for p in pts]; lons = [p[1] for p in pts]; ts = [p[2] for p in pts]
    bbox = (min(lons) - pad, max(lons) + pad, min(lats) - pad, max(lats) + pad)
    ds = _open(dataset_id, variables, bbox, min(ts) - 7200, max(ts) + 7200)
    out: list[dict[str, float | None]] = []
    slices: dict[float, object] = {}   # 每个时间片只下载一次，之后在内存里插值
    for la, lo, t in pts:
        if t not in slices:
            sl = ds.sel(time=np.datetime64(int(t), "s"), method="nearest")
            if "elevation" in sl.dims:
                sl = sl.isel(elevation=0)
            slices[t] = sl.load()
        sl = slices[t]
        row: dict[str, float | None] = {}
        for v in variables:
            val = oc.clean(sl[v].interp(latitude=la, longitude=lo, method="linear").values)
            if val is None:
                try:
                    val = oc.clean(sl[v].sel(latitude=la, longitude=lo, method="nearest", tolerance=0.1).values)
                except KeyError:
                    val = None
            row[v] = val
        out.append(row)
    return out


def compute(pts: list[tuple[float, float, float]], sampler=sample_dataset) -> list[dict]:
    """sampler 可注入（单测）。结果按输入顺序。"""
    wav_pts = [(a, b, float(oc.time_key(c, 10800))) for a, b, c in pts]
    cur_pts = [(a, b, float(oc.time_key(c, 3600))) for a, b, c in pts]
    key = ("pts", tuple(wav_pts), tuple(cur_pts))
    hit = _cache.get(key)
    if hit is not None:
        return hit
    wav = sampler(oc.WAV_DATASET, oc.WAV_VARS, wav_pts)
    cur = sampler(oc.CUR_DATASET, oc.CUR_VARS, cur_pts)
    res = []
    for (a, b, _), w, c in zip(pts, wav, cur):
        kn, to = oc.current_to_kn_dir(c.get("utotal"), c.get("vtotal"))
        h = w.get("VHM0"); d = w.get("VMDR")
        res.append({"lat": a, "lon": b,
                    "waveM": None if h is None else round(h, 2), "waveFrom": None if d is None else round(d, 0),
                    "curKn": kn, "curTo": to})
    _cache.put(key, res)
    return res


def _logged_in() -> bool:
    import os
    return os.path.exists(os.path.expanduser("~/.copernicusmarine/.copernicusmarine-credentials"))


@app.get("/api/v1/ocean/health")
def health():
    return {"ok": True, "loggedIn": _logged_in(), "attribution": ATTRIBUTION}


@app.get("/api/v1/ocean/points")
def points(lat: str = Query(...), lon: str = Query(...), t: str = Query(...)):
    try:
        pts = oc.parse_points(lat, lon, t)
    except oc.BadRequest as e:
        raise HTTPException(400, str(e))
    if not _logged_in():
        raise HTTPException(503, "服务器尚未登录 Copernicus Marine（在服务器执行 copernicusmarine login）")
    if not _limit.allow():
        raise HTTPException(429, "请求过于频繁，请稍后再试")
    started = time.time()
    try:
        with _lock:
            res = compute(pts)
    except Exception as e:   # 上游登录失效 / 网络 / 数据集变更：不泄露细节
        log.exception("copernicus 取数失败")
        name = type(e).__name__
        raise HTTPException(503, f"Copernicus Marine 取数失败（{name}）；若从未登录，请先在服务器执行 copernicusmarine login")
    return {"points": res, "source": "Copernicus Marine（GLOBAL_ANALYSISFORECAST PHY/WAV 001_024/001_027）",
            "attribution": ATTRIBUTION, "elapsedMs": int((time.time() - started) * 1000)}
