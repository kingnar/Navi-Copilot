---
name: navi-ios-build
description: Navi-Copilot 的构建、测试、打包无签名 IPA 与模拟器验收 Runbook。构建 / 出包 / 在模拟器里看效果时加载。
---

# 构建与验收 Runbook

1. 首次：`scripts/setup.sh`（启用钩子，装 xcodegen）。
2. 校验：`scripts/check.sh`（两包 `swift test` + 工程生成 + 模拟器构建 + 契约体检）。
3. 出包：`scripts/build_ipa.sh <X.Y.Z>`（版本必填，会注入包内 CFBundleShortVersionString 并 plutil 自检） → `build/NaviCopilot-<版本>.ipa`，脚本内含自检（MapLibre 嵌入、arm64、无加密段、无 debug.dylib）。
4. 模拟器验收：用 iOS Simulator MCP 先 `attach`，再 `launch` `build/DD-sim/Build/Products/Debug-iphonesimulator/NaviCopilot.app`（先 `xcodebuild -project App/NaviCopilot.xcodeproj -scheme NaviCopilot -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DD-sim build`；`check.sh` 构建到 `build/DD`，是另一目录，直接 launch 会看到旧包；新模拟器先 `xcrun simctl bootstatus <UDID> -b`）；iPad 用 `iPad Pro 13-inch (M5)`，iPhone 用 `iPhone 17`；截图并读控制台。
5. 签名：产物是无签名 IPA，由用户自行重签；M0 起每个里程碑都要用户真机重签启动一次。
6. 注意：模拟器测不到本地网络权限弹窗、UDP 广播与真实时序；`.xcodeproj` 由 XcodeGen 生成，不入库。
