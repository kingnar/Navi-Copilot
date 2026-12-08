import math
import sys, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import pytest
import ocean_core as oc

NOW = 1_800_000_000.0

def test_parse_ok_and_broadcast_time():
    p = oc.parse_points("31.2,30.5", "122.5,123.5", str(NOW + 3600), now=NOW)
    assert len(p) == 2 and p[0][2] == NOW + 3600 and p[1][1] == 123.5

@pytest.mark.parametrize("lat,lon,t", [
    ("1,2", "3", "1800000000"), ("x", "3", "1800000000"), ("95", "3", "1800000000"),
    ("1", "190", "1800000000"), ("1", "3", str(NOW + 7 * 86400)), ("1", "3", str(NOW - 2 * 86400)),
    ("1,2", "3,4", "1,2,3"), (",".join(["1"] * 41), ",".join(["2"] * 41), "1800000000"),
])
def test_parse_rejects(lat, lon, t):
    with pytest.raises(oc.BadRequest):
        oc.parse_points(lat, lon, t, now=NOW)

def test_current_conversion():
    kn, to = oc.current_to_kn_dir(0.0, 1.0)      # 向北 1 m/s
    assert abs(kn - 1.94) < 0.01 and to == 0
    kn, to = oc.current_to_kn_dir(1.0, 0.0)      # 向东
    assert to == 90
    kn, to = oc.current_to_kn_dir(-1.0, -1.0)    # 向西南
    assert to == 225 and abs(kn - math.sqrt(2) * 1.944) < 0.01
    assert oc.current_to_kn_dir(None, 1.0) == (None, None)
    assert oc.current_to_kn_dir(float("nan"), 1.0) == (None, None)

def test_time_key_rounds_to_step():
    assert oc.time_key(10800 * 5 + 5000, 10800) == 10800 * 5
    assert oc.time_key(10800 * 5 + 6000, 10800) == 10800 * 6

def test_cache_ttl_and_ratelimit():
    c = oc.TTLCache(ttl=10); c.put("a", 1, now=100)
    assert c.get("a", now=105) == 1 and c.get("a", now=111) is None
    r = oc.RateLimiter(2)
    assert r.allow(now=0) and r.allow(now=1) and not r.allow(now=2) and r.allow(now=61)

def test_compute_with_fake_sampler():
    import app
    app._cache = oc.TTLCache()
    def fake(ds, vars_, pts):
        if ds == oc.WAV_DATASET:
            return [{"VHM0": 1.234, "VMDR": 200.0} for _ in pts]
        return [{"utotal": 0.0, "vtotal": 0.5} for _ in pts]
    r = app.compute([(31.0, 122.0, NOW)], sampler=fake)
    assert r == [{"lat": 31.0, "lon": 122.0, "waveM": 1.23, "waveFrom": 200.0, "curKn": 0.97, "curTo": 0.0}]


def test_parse_rejects_global_span():
    # 审 P03：两个对角点不得换来整张全球网格
    with pytest.raises(oc.BadRequest):
        oc.parse_points("-80,90", "-180,180", "1000", now=1000)


def test_parse_rejects_too_many_slices():
    ts = ",".join(str(1000 + i * 3600) for i in range(13))
    la = ",".join(["30"] * 13); lo = ",".join(["120"] * 13)
    with pytest.raises(oc.BadRequest):
        oc.parse_points(la, lo, ts, now=1000)


def test_ratelimiter_per_key_isolated():
    r = oc.RateLimiter(2)
    assert r.allow("a", now=0) and r.allow("a", now=1) and not r.allow("a", now=2)
    assert r.allow("b", now=2)            # 另一来源不受影响


def test_token_check():
    # fail-closed：未配置令牌默认拒绝，仅显式 allow_anon 才放行（审核 N-13）
    assert not oc.check_token(None, None) and not oc.check_token("", "x")
    assert oc.check_token(None, None, allow_anon=True) and oc.check_token("", "x", allow_anon=True)
    assert oc.check_token("s3cret", "s3cret")
    assert not oc.check_token("s3cret", None) and not oc.check_token("s3cret", "") and not oc.check_token("s3cret", "wrong")


def test_parse_points_across_dateline():
    p = oc.parse_points("30.0,30.0", "179.0,-179.0", str(NOW), now=NOW)
    assert len(p) == 2 and abs(oc.lon_span_deg([179.0, -179.0]) - 2.0) < 1e-6


def test_ratelimiter_is_blocked_and_xff_trust():
    import app as relay_app
    from types import SimpleNamespace
    rl = oc.RateLimiter(2)
    assert not rl.is_blocked("x", now=0)
    assert rl.allow("x", now=0) and rl.allow("x", now=1) and rl.is_blocked("x", now=2)
    untrusted_req = SimpleNamespace(client=SimpleNamespace(host="203.0.113.9"), headers={"x-forwarded-for": "1.2.3.4"})
    trusted_req = SimpleNamespace(client=SimpleNamespace(host="127.0.0.1"), headers={"x-forwarded-for": "1.2.3.4, 5.6.7.8"})
    assert relay_app._client_ip(untrusted_req) == "203.0.113.9"
    assert relay_app._client_ip(trusted_req) == "5.6.7.8"


def test_is_blocked_does_not_create_keys_for_unknown_sources():
    rl = oc.RateLimiter(3)
    for i in range(500):
        assert rl.is_blocked(f"ip{i}", now=NOW) is False
    assert rl.hits == {}


def test_is_blocked_still_blocks_after_limit():
    rl = oc.RateLimiter(2)
    assert rl.allow("a", now=NOW)
    assert rl.allow("a", now=NOW + 1)
    assert rl.is_blocked("a", now=NOW + 2) is True
    assert rl.is_blocked("a", now=NOW + 61) is False   # 窗口过后解除


def test_timed_lock_times_out_instead_of_waiting_forever():
    import threading
    lock = threading.Lock()
    lock.acquire()
    try:
        with pytest.raises(oc.Busy):
            with oc.timed_lock(lock, 0.05):
                pass
    finally:
        lock.release()
    with oc.timed_lock(lock, 0.05):       # 释放后可正常获取，且退出时自动释放
        assert lock.locked()
    assert not lock.locked()
