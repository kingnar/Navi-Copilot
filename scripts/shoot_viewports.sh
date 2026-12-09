#!/usr/bin/env bash
# 批量截取固定视口，供与 NOAA ENC Online 同视口人工对照。
# 用法：scripts/shoot_viewports.sh <模拟器UDID> [输出目录，默认 build/viewports]
# 前提：该模拟器已装好当前构建（build/DD-sim），并已按 docs/testdata/README.md 播种 8 幅旧金山湾图幅、缓存重建完毕。
# 额外启动参数（如 -s52SizePreset 1）可经环境变量 EXTRA_ARGS 传入。
set -euo pipefail
cd "$(dirname "$0")/.."
UDID="${1:?用法: $0 <模拟器UDID> [输出目录]}"
OUT="${2:-build/viewports}"
BUNDLE=com.kingnar.navicopilot
mkdir -p "$OUT"
xcrun simctl bootstatus "$UDID" -b >/dev/null
while IFS=$'\t' read -r name lat lon zoom _; do
  case "$name" in ''|'#'*) continue ;; esac
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  # shellcheck disable=SC2086
  xcrun simctl launch "$UDID" "$BUNDLE" -debugCamera "${lat},${lon},${zoom}" -s52DisplayCategory 2 ${EXTRA_ARGS:-} >/dev/null
  sleep 9   # 等界面与图层加载完再截屏（过早点击 / 截屏会落空）
  xcrun simctl io "$UDID" screenshot "$OUT/${name}.png" >/dev/null
  echo "已保存 $OUT/${name}.png"
done < docs/testdata/viewports.tsv
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
echo "完成。验收后请执行：xcrun simctl shutdown all && pkill -f navi-emitter"
