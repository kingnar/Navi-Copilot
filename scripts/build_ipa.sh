#!/usr/bin/env bash
# 构建无签名 IPA（用户自行重签）并自检。用法：scripts/build_ipa.sh <版本号>（必填，如 0.9.19；会注入包内 CFBundleShortVersionString 并自检）
set -euo pipefail
cd "$(dirname "$0")/.."

VER="${1:-}"
[[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "[build_ipa] 用法：scripts/build_ipa.sh <X.Y.Z>（版本号必填）" >&2; exit 2; }
# build 号取 project.yml 当前值（发版时与版本号一起改）
BUILD_NO="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*["'\'']*\([0-9][0-9]*\)["'\'']*.*/\1/p' App/project.yml | head -n1)"
[[ "$BUILD_NO" =~ ^[0-9]+$ ]] || { echo "[build_ipa] 读不到有效的 CURRENT_PROJECT_VERSION" >&2; exit 2; }
ARCHIVE=build/NaviCopilot.xcarchive
STAGE=build/ipa
OUT="build/NaviCopilot-${VER}.ipa"

step() { echo "==> $*"; }
fail() { echo "[build_ipa] 失败：$*" >&2; exit 1; }

step "生成工程"
xcodegen generate --spec App/project.yml >/dev/null

step "archive（无签名）"
rm -rf "$ARCHIVE" "$STAGE"
xcodebuild -project App/NaviCopilot.xcodeproj -scheme NaviCopilot -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/DD -clonedSourcePackagesDirPath build/SPM \
  -archivePath "$ARCHIVE" MARKETING_VERSION="$VER" CURRENT_PROJECT_VERSION="$BUILD_NO" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" archive > build/archive.log 2>&1 \
  || { tail -30 build/archive.log; fail "xcodebuild archive"; }

APP="$ARCHIVE/Products/Applications/NaviCopilot.app"
[[ -d "$APP" ]] || fail "归档里没有 NaviCopilot.app"

step "自检"
[[ -d "$APP/Frameworks/MapLibre.framework" ]] || fail "缺 Frameworks/MapLibre.framework"
BIN="$APP/NaviCopilot"
otool -L "$BIN" | grep -q '@rpath/MapLibre.framework' || fail "主程序未链接 @rpath/MapLibre.framework"
otool -l "$BIN" | grep -A2 LC_RPATH | grep -q '@executable_path/Frameworks' || fail "rpath 缺 @executable_path/Frameworks"
if find "$APP" -name '*.debug.dylib' | grep -q .; then fail "包内含 *.debug.dylib"; fi
while IFS= read -r f; do
  if file "$f" | grep -q 'Mach-O'; then
    lipo -archs "$f" | grep -qx 'arm64' || fail "非纯 arm64：$f（$(lipo -archs "$f")）"
  fi
done < <(find "$APP" -type f \( -perm -u+x -o -name '*.dylib' \))
otool -l "$BIN" | grep -A4 LC_ENCRYPTION_INFO | grep -q 'cryptid 1' && fail "存在有效加密段"
[[ -f "$APP/style/style.json" ]] || fail "缺 style/style.json"
GOT="$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")"
[[ "$GOT" == "$VER" ]] || fail "包内版本 $GOT ≠ 期望 $VER"
echo "[build_ipa] 自检通过"

step "打包 IPA"
mkdir -p "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/NaviCopilot.app"
(cd "$STAGE" && zip -qry -X "../$(basename "$OUT")" Payload)
[[ -d "$ARCHIVE/dSYMs" ]] && ditto "$ARCHIVE/dSYMs" "build/dSYMs-${VER}"
echo "[build_ipa] 产出：${OUT}（$(du -h "$OUT" | cut -f1)）"
