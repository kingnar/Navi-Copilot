#!/usr/bin/env bash
# 发布闸门（契约 v1.1）：默认 dry-run 不改任何东西；--confirm 才归档 CHANGELOG、提交、打 tag、部署；--push 才推送远端。
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  cat <<'EOF'
用法: scripts/release.sh --version X.Y.Z [--agent <claude-code|codex|antigravity|human>] [--confirm] [--push]
  默认 dry-run：只展示将发生的变更。--confirm 前必须先给用户看 dry-run 结果并取得确认。
EOF
}

VERSION="" CONFIRM=0 PUSH=0 AGENT="${XA_AGENT:-human}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="${2:-}"; shift 2 ;;
    --agent) AGENT="${2:-}"; shift 2 ;;
    --confirm) CONFIRM=1; shift ;;
    --push) PUSH=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "[release] 未知参数: $1" >&2; usage; exit 2 ;;
  esac
done

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "[release] --version 必须形如 X.Y.Z" >&2; exit 2; }
case "$AGENT" in claude-code|codex|antigravity|human) ;; *) echo "[release] --agent 取值无效: $AGENT" >&2; exit 2 ;; esac
TAG="v${VERSION}"
TODAY="$(date +%F)"
if [[ $CONFIRM -eq 1 ]]; then MODE="执行"; else MODE="dry-run"; fi
echo "[release] 模式：${MODE}｜版本：${TAG}｜发布端：${AGENT}"

# —— 前置闸门（dry-run 与执行共用）——
[[ -z "$(git status --porcelain)" ]] || { echo "[release] 工作区不干净，请先提交" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then echo "[release] ${TAG} 已存在" >&2; exit 1; fi
# 分支闸门：只允许在发布分支上发版（XA_RELEASE_BRANCH 可改，默认 main）
WANT_BRANCH="${XA_RELEASE_BRANCH:-main}"
CUR_BRANCH="$(git symbolic-ref --short -q HEAD || echo '(detached)')"
[[ "$CUR_BRANCH" == "$WANT_BRANCH" ]] || { echo "[release] 当前分支 ${CUR_BRANCH} 不是发布分支 ${WANT_BRANCH}（可用 XA_RELEASE_BRANCH 指定）" >&2; exit 1; }
# 版本闸门：新版本必须大于最新 vX.Y.Z tag
LATEST="$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | python3 -c '
import re, sys
vs = [tuple(map(int, m.groups())) for t in sys.stdin if (m := re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)", t.strip()))]
print(".".join(map(str, max(vs))) if vs else "")')"
if [[ -n "$LATEST" ]] && ! python3 -c 'import sys; a, b = (tuple(map(int, v.split("."))) for v in sys.argv[1:]); sys.exit(0 if a > b else 1)' "$VERSION" "$LATEST"; then
  echo "[release] 新版本 ${VERSION} 必须大于最新 tag v${LATEST}" >&2; exit 1
fi
if [[ $PUSH -eq 1 ]] && ! git remote get-url origin >/dev/null 2>&1; then echo "[release] 未配置 origin，无法 --push" >&2; exit 1; fi
scripts/check.sh

# —— CHANGELOG 归档（dry-run 只预览）——
python3 - "$VERSION" "$TODAY" "$CONFIRM" <<'PY'
import pathlib, re, sys
version, today, confirm = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
p = pathlib.Path("CHANGELOG.md")
if not p.is_file():
    sys.exit("[release] 缺少 CHANGELOG.md")
lines = p.read_text(encoding="utf-8").splitlines(keepends=True)
try:
    idx = next(i for i, l in enumerate(lines) if l.strip() == "## [Unreleased]")
except StopIteration:
    sys.exit("[release] CHANGELOG.md 缺少 '## [Unreleased]' 段")
end = next((j for j in range(idx + 1, len(lines)) if lines[j].startswith("## ")), len(lines))
body = [l for l in lines[idx + 1:end] if l.strip() and not l.startswith("### ")]
if not body:
    sys.exit("[release] [Unreleased] 为空：请先记录本次变更")
print("[release] 将归档的变更：")
print("".join(lines[idx + 1:end]).rstrip())
heading = f"## [{version}] - {today}\n"
print(f"[release] 新版本标题：{heading.strip()}")
if confirm:
    lines[idx + 1:idx + 1] = ["\n", heading]
    p.write_text("".join(lines), encoding="utf-8")
    pp = pathlib.Path("pyproject.toml")
    if pp.is_file():
        txt = pp.read_text(encoding="utf-8")
        new = re.sub(r'(?m)^(version\s*=\s*")[^"]*(")', rf'\g<1>{version}\g<2>', txt, count=1)
        if new != txt:
            pp.write_text(new, encoding="utf-8")
            print(f"[release] pyproject.toml 版本 -> {version}")
PY

DEPLOY=scripts/deploy.sh
if [[ $CONFIRM -eq 0 ]]; then
  echo "[release] (dry-run) 将提交 'chore(release): ${TAG}' 并创建注解 tag ${TAG}"
  if [[ -x "$DEPLOY" ]]; then echo "[release] (dry-run) 调用 ${DEPLOY} --dry-run"; "$DEPLOY" --dry-run; else echo "[release] 无 ${DEPLOY}，跳过部署"; fi
  [[ $PUSH -eq 1 ]] && echo "[release] (dry-run) 将执行 git push origin HEAD --follow-tags"
  echo "[release] dry-run 完成，未做任何修改。确认后追加 --confirm 执行。"
  exit 0
fi

rollback() {
  echo "[release] 失败，回滚工作区改动" >&2
  for f in CHANGELOG.md pyproject.toml uv.lock; do [[ -f "$f" ]] && git checkout -- "$f" 2>/dev/null || true; done
}
trap rollback ERR
if [[ -f uv.lock ]] && ! git diff --quiet -- pyproject.toml; then uv lock --offline || uv lock; fi
git add -A CHANGELOG.md
[[ -f pyproject.toml ]] && git add pyproject.toml
[[ -f uv.lock ]] && git add uv.lock
git commit -q -m "chore(release): ${TAG}" -m "Agent: ${AGENT}"
trap - ERR
git tag -a "$TAG" -m "release ${TAG}"
echo "[release] 已提交并创建 tag ${TAG}"

if [[ -x "$DEPLOY" ]]; then
  echo "[release] 调用 ${DEPLOY}"
  "$DEPLOY" || { echo "[release] 部署失败：tag 已保留，修复后可单独重跑 ${DEPLOY}" >&2; exit 1; }
fi
if [[ $PUSH -eq 1 ]]; then git push origin HEAD --follow-tags; echo "[release] 已推送"; fi
echo "[release] 完成：${TAG}"
