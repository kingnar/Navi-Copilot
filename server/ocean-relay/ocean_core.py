"""Copernicus Marine 中转的纯逻辑部分（不联网，便于单测）。

数据集（STAC 目录核对于 2026-12-07）：
- 海流：GLOBAL_ANALYSISFORECAST_PHY_001_024 / cmems_mod_glo_phy_anfc_merged-uv_PT1H-i_202211，
  变量 utotal / vtotal（m/s，含海洋环流 + 潮流 + 波浪 Stokes 漂移），逐小时，0.083°。
- 海浪：GLOBAL_ANALYSISFORECAST_WAV_001_027 / cmems_mod_glo_wav_anfc_0.083deg_PT3H-i_202411，
  变量 VHM0（有效波高 m）、VMDR（平均波向，来向，度），3 小时，0.083°。
"""
from __future__ import annotations

import contextlib
import math
import threading
import time
from dataclasses import dataclass, field

MAX_POINTS = 40
MAX_SPAN_DEG = 25.0   # 单次请求经 / 纬度跨度上限，防一次拉取全球网格（审 P03）
MAX_SLICES = 12
MAX_AHEAD_S = 6 * 86400
MAX_BEHIND_S = 86400
MS_TO_KN = 1.0 / 0.514444

CUR_DATASET = "cmems_mod_glo_phy_anfc_merged-uv_PT1H-i_202211"
CUR_VARS = ["utotal", "vtotal"]
WAV_DATASET = "cmems_mod_glo_wav_anfc_0.083deg_PT3H-i_202411"
WAV_VARS = ["VHM0", "VMDR"]


class BadRequest(ValueError):
    pass


def lon_span_deg(lons: list[float]) -> float:
    """计算经度集合在 [-180, 180] 圆周上的最小覆盖弧度（支持跨 180° 日界线）。"""
    if len(lons) <= 1:
        return 0.0
    s = sorted(lons)
    max_gap = max(s[i + 1] - s[i] for i in range(len(s) - 1))
    wrap_gap = (s[0] + 360.0) - s[-1]
    return 360.0 - max(max_gap, wrap_gap)


def parse_points(lat: str, lon: str, t: str, now: float | None = None) -> list[tuple[float, float, float]]:
    """把逗号分隔的查询参数解析为 [(lat, lon, unix秒)]。t 允许只给一个值（对所有点生效）。"""
    now = time.time() if now is None else now
    try:
        la = [float(x) for x in lat.split(",") if x != ""]
        lo = [float(x) for x in lon.split(",") if x != ""]
        ts = [float(x) for x in t.split(",") if x != ""]
    except ValueError as e:
        raise BadRequest("参数含非数字") from e
    if not la or len(la) != len(lo):
        raise BadRequest("lat / lon 个数不一致或为空")
    if len(la) > MAX_POINTS:
        raise BadRequest(f"最多 {MAX_POINTS} 个点")
    if len(ts) == 1:
        ts = ts * len(la)
    if len(ts) != len(la):
        raise BadRequest("t 的个数须为 1 或与点数相同")
    out = []
    for a, b, c in zip(la, lo, ts):
        if not (-80 <= a <= 90 and -180 <= b <= 180):
            raise BadRequest("坐标越界")
        if not (now - MAX_BEHIND_S <= c <= now + MAX_AHEAD_S):
            raise BadRequest("时间超出可查范围（过去 1 天到未来 6 天）")
        out.append((a, b, c))
    if max(a for a, _, _ in out) - min(a for a, _, _ in out) > MAX_SPAN_DEG or lon_span_deg([b for _, b, _ in out]) > MAX_SPAN_DEG:
        raise BadRequest(f"请求范围过大（经纬度跨度须 ≤ {MAX_SPAN_DEG}°）")
    if len({c for _, _, c in out}) > MAX_SLICES:
        raise BadRequest(f"时间片过多（≤ {MAX_SLICES}）")
    return out


def time_key(t: float, step_s: int) -> int:
    """取最近的整步长时刻（缓存键 / 取数时刻）。"""
    return int(round(t / step_s)) * step_s


def current_to_kn_dir(u: float | None, v: float | None) -> tuple[float | None, float | None]:
    """东向 u、北向 v（m/s）→ (流速 kn, 流向去向 °)。"""
    if u is None or v is None or math.isnan(u) or math.isnan(v):
        return None, None
    speed = math.hypot(u, v) * MS_TO_KN
    return round(speed, 2), round((math.degrees(math.atan2(u, v)) + 360) % 360, 0)


def clean(x) -> float | None:
    if x is None:
        return None
    try:
        f = float(x)
    except (TypeError, ValueError):
        return None
    return None if math.isnan(f) or math.isinf(f) else f


@dataclass
class TTLCache:
    ttl: float = 1800.0
    _d: dict = field(default_factory=dict)

    def get(self, k, now: float | None = None):
        now = time.time() if now is None else now
        v = self._d.get(k)
        if v and now - v[0] < self.ttl:
            return v[1]
        return None

    def put(self, k, val, now: float | None = None):
        now = time.time() if now is None else now
        if len(self._d) > 2000:
            self._d.clear()
        self._d[k] = (now, val)


class RateLimiter:
    """滑动窗口限流（线程安全）：可按键（来源 IP）分别计数，防止个别来源耗尽全局额度（审 P03）。"""

    def __init__(self, per_minute: int = 60, max_keys: int = 2000):
        self.per_minute = per_minute
        self.max_keys = max_keys
        self.hits: dict[str, list[float]] = {}
        self._lock = threading.Lock()

    def is_blocked(self, key: str = "", now: float | None = None) -> bool:
        now = time.time() if now is None else now
        with self._lock:
            h = [x for x in self.hits.get(key, []) if now - x < 60]
            # 只读判断不得为每个陌生来源写入新键（审核 C-14）：空窗口直接清掉，防内存被轮换来源撑大
            if h:
                self.hits[key] = h
            else:
                self.hits.pop(key, None)
            return len(h) >= self.per_minute

    def allow(self, key: str = "", now: float | None = None) -> bool:
        now = time.time() if now is None else now
        with self._lock:
            h = [x for x in self.hits.get(key, []) if now - x < 60]
            if len(h) >= self.per_minute:
                self.hits[key] = h
                return False
            h.append(now)
            self.hits[key] = h
            if len(self.hits) > self.max_keys:   # 清掉已过期的键，防内存被伪造来源撑大
                self.hits = {k: v for k, v in self.hits.items() if v and now - v[-1] < 60}
            return True


class Busy(Exception):
    """串行取数锁等待超时：上游取数较慢时，排队请求不得无限占用线程池（审核 C-14）。"""


@contextlib.contextmanager
def timed_lock(lock, timeout: float):
    if not lock.acquire(timeout=timeout):
        raise Busy()
    try:
        yield
    finally:
        lock.release()


def check_token(expected: str | None, given: str | None, allow_anon: bool = False) -> bool:
    """共享令牌校验（fail-closed）：未配置令牌时默认拒绝，只有显式 allow_anon=True 才放行；比较用常量时间。"""
    if not expected:
        return allow_anon
    if not given:
        return False
    import hmac
    return hmac.compare_digest(expected.encode(), given.encode())
