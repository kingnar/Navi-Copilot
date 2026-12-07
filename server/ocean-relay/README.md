# ocean-relay（Copernicus Marine 浪 / 海流中转）

部署位置：`oci-sg:/opt/ocean-relay`（systemd：`ocean-relay.service`，监听 `127.0.0.1:8789`，Caddy 在 `relay.example.com:8443/api/v1/ocean/*` 转发）。

- `GET /api/v1/ocean/health` → `{ok, loggedIn}`
- `GET /api/v1/ocean/points?lat=a,b&lon=c,d&t=unix[,unix…]` → 每点 `waveM / waveFrom（来向）/ curKn / curTo（去向）`
- 数据集：海流 `cmems_mod_glo_phy_anfc_merged-uv_PT1H-i_202211`（utotal / vtotal，含潮流与波浪漂流）；海浪 `cmems_mod_glo_wav_anfc_0.083deg_PT3H-i_202411`（VHM0 / VMDR）。
- 限制：≤ 40 点、经 / 纬度跨度 ≤ 25°、时间片 ≤ 12、全局 60 次/分钟 + 单来源 IP 20 次/分钟、结果缓存 30 分钟。
- 鉴权（可选）：环境变量 `RELAY_TOKEN` 非空时，`/points` 须带请求头 `X-Relay-Key`（常量时间比较；错误口令每 IP 每分钟 ≤ 10 次，超出 429）；`/health` 不鉴权且不含敏感信息。未设置则不鉴权（兼容旧客户端）。错误响应不含运维命令与异常类名，细节只进服务器日志。

## 账号（只放服务器，不进仓库 / 对话）
在服务器上自己执行一次（密码在提示符里输入，不会回显）：

    ssh oci-sg
    /opt/ocean-relay/venv/bin/copernicusmarine login

凭据写入 `~/.copernicusmarine/.copernicusmarine-credentials`（运行用户 ubuntu）。验证：`curl -s 127.0.0.1:8789/api/v1/ocean/health` 的 `loggedIn` 为 true。

## 启用鉴权（部署时由用户自己做，口令不进对话 / 仓库）
    ssh oci-sg
    sudo install -m 600 -o ubuntu /dev/null /opt/ocean-relay/relay.conf
    echo "RELAY_TOKEN=$(openssl rand -hex 24)" | sudo tee /opt/ocean-relay/relay.conf >/dev/null
    sudo systemctl edit ocean-relay        # 加入：[Service]\nEnvironmentFile=/opt/ocean-relay/relay.conf
    sudo systemctl restart ocean-relay
    # 在服务器上自己查看口令，填到 App「天气 → 浪 / 海流中转地址 → 访问口令」
回滚：删去 EnvironmentFile 行并重启即回到不鉴权。

## 测试 / 部署
    python3 -m venv /tmp/v && /tmp/v/bin/pip install pytest fastapi numpy xarray httpx && /tmp/v/bin/python -m pytest -q server/ocean-relay/tests
    scp server/ocean-relay/{app.py,ocean_core.py} oci-sg:/opt/ocean-relay/app/ && ssh oci-sg 'sudo systemctl restart ocean-relay'

Caddy 改动前备份在 `/etc/caddy/Caddyfile.bak.20261207_ocean`（回滚：恢复该文件后 `sudo systemctl reload caddy`；停服务：`sudo systemctl disable --now ocean-relay`）。
