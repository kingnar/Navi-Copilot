"""Navi-Copilot 的 Copernicus Marine 中转：只暴露「点 + 时刻 → 浪高 / 浪向 / 流速 / 流向」。

账号只存在于服务器（copernicusmarine login 写入运行用户的凭据文件），不进代码、不进日志、不返回给客户端。
"""
from __future__ import annotations

import logging
import threading
import time

import os

from fastapi import FastAPI, HTTPException, Query, Request

import ocean_core as oc

log = logging.getLogger("ocean-relay")
app = FastAPI(title="ocean-relay", docs_url=None, redoc_url=None, openapi_url=None)
_cache = oc.TTLCache()
_limit = oc.RateLimiter(60)        # 全局：保护上游账号
_ip_limit = oc.RateLimiter(20)     # 单来源 IP：个别来源不能耗尽全局额度
_bad_auth = oc.RateLimiter(10)     # 令牌错误的尝试次数（每 IP 每分钟）
TOKEN = os.environ.get("RELAY_TOKEN") or None   # 共享令牌
# fail-closed：未设令牌时默认拒绝所有取数请求；仅当运维显式设置 RELAY_ALLOW_ANON=1 才允许匿名（不建议，会被陌生人消耗上游额度）
ALLOW_ANON = os.environ.get("RELAY_ALLOW_ANON") == "1"
TRUSTED_PROXIES = {x.strip() for x in os.environ.get("RELAY_TRUSTED_PROXIES", "127.0.0.1,::1").split(",") if x.strip()}
_lock = threading.Lock()   # 工具箱 / xarray 取数串行，避免并发打爆内存
try:
    LOCK_TIMEOUT = max(1.0, float(os.environ.get("RELAY_LOCK_TIMEOUT", "30")))   # 排队等锁上限（秒），超时返回 503（审核 C-14）
except ValueError:
    LOCK_TIMEOUT = 30.0
ATTRIBUTION = "Generated using E.U. Copernicus Marine Service Information"


def _client_ip(request: Request) -> str:
    peer = request.client.host if request.client else ""
    if peer in TRUSTED_PROXIES:
        xff = request.headers.get("x-forwarded-for", "")
        if xff:
            return xff.split(",")[-1].strip() or peer or "?"
    return peer or "?"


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


def _sample_box(dataset_id: str, variables: list[str], pts: list[tuple[float, float, float]]) -> list[dict[str, float | None]]:
    """逐点取值（双线性插值；陆地 / 近岸缺值时退回 0.1° 内最近格点）。"""
    import numpy as np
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


def sample_dataset(dataset_id: str, variables: list[str], pts: list[tuple[float, float, float]]) -> list[dict[str, float | None]]:
    """跨 180° 日界线时拆分东/西半球子框，避免一次拉取 360° 全球网格。"""
    lons = [p[1] for p in pts]
    if max(lons) - min(lons) <= 180.0:
        return _sample_box(dataset_id, variables, pts)
    east_idx = [i for i, p in enumerate(pts) if p[1] >= 0]
    west_idx = [i for i, p in enumerate(pts) if p[1] < 0]
    out: list[dict[str, float | None] | None] = [None] * len(pts)
    if east_idx:
        for i, row in zip(east_idx, _sample_box(dataset_id, variables, [pts[i] for i in east_idx])):
            out[i] = row
    if west_idx:
        for i, row in zip(west_idx, _sample_box(dataset_id, variables, [pts[i] for i in west_idx])):
            out[i] = row
    return [r or {} for r in out]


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
    return {"ok": True, "attribution": ATTRIBUTION}   # 不暴露上游登录态


@app.get("/api/v1/ocean/points")
def points(request: Request, lat: str = Query(...), lon: str = Query(...), t: str = Query(...)):
    ip = _client_ip(request)
    if not TOKEN and not ALLOW_ANON:
        raise HTTPException(503, "中转未配置访问口令（服务端须设置 RELAY_TOKEN）")
    if _bad_auth.is_blocked(ip):
        raise HTTPException(429, "尝试过于频繁")
    if not oc.check_token(TOKEN, request.headers.get("x-relay-key"), ALLOW_ANON):
        _bad_auth.allow(ip)
        raise HTTPException(401, "未授权：请在 App 的天气页填写中转访问口令")
    if not _ip_limit.allow(ip):
        raise HTTPException(429, "请求过于频繁，请稍后再试")
    try:
        pts = oc.parse_points(lat, lon, t)
    except oc.BadRequest as e:
        raise HTTPException(400, str(e))
    if not _logged_in():
        raise HTTPException(503, "服务暂不可用")   # 不向公网泄露运维命令
    if not _limit.allow():
        raise HTTPException(429, "请求过于频繁，请稍后再试")
    started = time.time()
    try:
        with oc.timed_lock(_lock, LOCK_TIMEOUT):
            res = compute(pts)
    except oc.Busy:
        raise HTTPException(503, "服务繁忙，请稍后再试")
    except Exception as e:   # 上游登录失效 / 网络 / 数据集变更：不泄露细节
        log.exception("copernicus 取数失败")
        raise HTTPException(503, "上游取数失败，请稍后再试")   # 细节只进服务器日志
    return {"points": res, "source": "Copernicus Marine（GLOBAL_ANALYSISFORECAST PHY/WAV 001_024/001_027）",
            "attribution": ATTRIBUTION, "elapsedMs": int((time.time() - started) * 1000)}
