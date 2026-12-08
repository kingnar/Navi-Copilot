#!/usr/bin/env bash
# 离线校验（契约 v1）：编译 + 测试 + 契约体检；任一失败即非零退出，且不在仓库内留下产物。
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1

step() { echo "==> $*"; }

if [[ -f pyproject.toml ]]; then
  PY=.venv/bin/python
  [[ -x "$PY" ]] || { echo "[check] 未找到 .venv，请先运行 scripts/setup.sh" >&2; exit 1; }
  step "语法编译（内存中，不写 .pyc）"
  "$PY" - <<'PY'
import pathlib, sys
bad = 0
for root in ("src", "tests", "scripts"):
    for f in sorted(pathlib.Path(root).rglob("*.py")) if pathlib.Path(root).is_dir() else []:
        try:
            compile(f.read_text(encoding="utf-8"), str(f), "exec")
        except SyntaxError as e:
            print(f"[check] 语法错误: {f}:{e.lineno}: {e.msg}", file=sys.stderr)
            bad = 1
sys.exit(bad)
PY
  if [[ -d tests ]]; then
    step "单元测试"
    "$PY" -m pytest -q -p no:cacheprovider
  fi
fi

# 在此追加本项目的其他离线检查
for pkg in NaviCore S57Kit; do
  step "swift test：$pkg"
  # 只跑一遍：输出落临时文件，失败时打印尾部，成功时只显示摘要（此前跑两遍，白耗时）
  LOG="$(mktemp -t navi-swifttest)"
  if (cd "Packages/$pkg" && swift test > "$LOG" 2>&1); then tail -3 "$LOG"; rm -f "$LOG"
  else tail -30 "$LOG"; rm -f "$LOG"; echo "[check] $pkg 单测失败" >&2; exit 1; fi
done

# 中转服务测试：本机装有 pytest 才跑，否则明示跳过（不静默）
if [[ -d server/ocean-relay/tests ]]; then
  if python3 -c "import pytest" >/dev/null 2>&1; then
    step "pytest：server/ocean-relay"
    (cd server/ocean-relay && PYTHONDONTWRITEBYTECODE=1 python3 -m pytest -q -p no:cacheprovider tests) || { echo "[check] ocean-relay 测试失败" >&2; exit 1; }
  else
    echo "[check] 跳过 ocean-relay pytest：本机无 pytest（pip install pytest 后可启用）"
  fi
fi

step "App 工程生成 + 模拟器构建"
command -v xcodegen >/dev/null 2>&1 || { echo "[check] 缺 xcodegen，请先 scripts/setup.sh" >&2; exit 1; }
xcodegen generate --spec App/project.yml >/dev/null
mkdir -p build
xcodebuild -project App/NaviCopilot.xcodeproj -scheme NaviCopilot -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DD -clonedSourcePackagesDirPath build/SPM \
  CODE_SIGNING_ALLOWED=NO build > build/check-build.log 2>&1 \
  || { tail -30 build/check-build.log; echo "[check] App 模拟器构建失败" >&2; exit 1; }


DOCTOR="${XA_DOCTOR:-${HOME}/.agents/bin/agent-doctor}"
if [[ -x "$DOCTOR" ]]; then
  step "契约体检"
  "$DOCTOR" --quiet .
else
  echo "[check] 跳过契约体检（本机无 agent-doctor）"
fi
echo "[check] 全部通过"
