#!/usr/bin/env bash
# 幂等初始化（契约 v1.1）：启用 .githooks、同步依赖。可重复执行；需联网。
set -euo pipefail
cd "$(dirname "$0")/.."

if git rev-parse --git-dir >/dev/null 2>&1; then
  if [[ "$(git config --get core.hooksPath || true)" == ".githooks" ]]; then
    echo "[setup] .githooks 已启用（core.hooksPath）"
  elif git config core.hooksPath .githooks 2>/dev/null; then
    echo "[setup] 已启用 .githooks（core.hooksPath）"
  else
    # Codex workspace-write 沙箱中 .git 只读：只告警，不中断后续依赖同步
    echo "[setup] 警告：无法写入 .git/config（沙箱只读？），提交钩子未启用。请在可写环境执行：git config core.hooksPath .githooks" >&2
  fi
fi

if [[ -f pyproject.toml ]]; then
  command -v uv >/dev/null 2>&1 || { echo "[setup] 缺少 uv，请先安装：brew install uv" >&2; exit 1; }
  if ! uv sync; then
    echo "[setup] uv sync 失败。若在 Codex 沙箱内：需要联网且可写 ~/.cache/uv，请按审批提权后重跑 scripts/setup.sh" >&2
    exit 1
  fi
  echo "[setup] Python 依赖已同步到 .venv（请提交 uv.lock）"
fi

# 在此追加本项目的其他初始化步骤（保持幂等）
if ! command -v xcodegen >/dev/null 2>&1; then
  command -v brew >/dev/null 2>&1 || { echo "[setup] 缺少 Homebrew，无法安装 xcodegen" >&2; exit 1; }
  brew install xcodegen
fi
echo "[setup] xcodegen $(xcodegen --version | head -1)"
echo "[setup] 完成"
