#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
umask 077
[[ "$GITHUB_ACTIONS" == true && "$(uname -s)" == Darwin && -n "$RUNNER_TEMP" ]]
[[ $# -eq 1 && -f "$1" && "$1" == /*.dmg ]]
src=$(cd "$(dirname "$0")" && pwd)
box=$(mktemp -d "$RUNNER_TEMP/lb-update.XXXXXXXX")
box=$(cd "$box" && pwd -P)
mkdir "$box/home" "$box/mount"
export HOME="$box/home" CODEX_PLUS_TEST_SANDBOX="$box"
unset CODEX_HOME CLAUDE_CONFIG_DIR
dmg="$1"
version=$(node -p "require('./apps/codex-plus-manager/package.json').version")
[[ "$(basename "$dmg")" == "LinkBridge-Connect-$version-mac-universal.dmg" ]]
digest=$(awk 'NR == 1 {print $1}' "$dmg.sha256")
[[ "$digest" =~ ^[a-f0-9]{64}$ ]]
xcrun swiftc -parse-as-library -swift-version 5 -D CONNECT_UPDATE_TESTS \
  -target "$(uname -m)-apple-macosx12.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -framework AppKit -framework CryptoKit "$src/Update.swift" "$src/UpdateTests.swift" -o "$box/check"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$box/mount" "$dmg"
trap 'hdiutil detach "$box/mount"' EXIT
app="$box/LinkBridge Connect.app"
ditto "$box/mount/LinkBridge Connect.app" "$app"
hdiutil detach "$box/mount"
trap - EXIT
updater="$app/Contents/Helpers/LinkBridgeUpdate"
test -x "$updater"
codesign --verify --strict "$updater"
rc=0
"$updater" "$dmg" "$version" "$digest" "0.0.1" >"$box/refused.log" || rc=$?
[[ "$rc" == 2 ]]
grep -q '^ERROR ' "$box/refused.log"
# 在隔离副本中使用测试主程序，真实更新助手和实际 DMG 保持不变。
for cpu in arm64 x86_64; do
  xcrun swiftc -parse-as-library -swift-version 5 -D CONNECT_PARENT_FIXTURE \
    -target "$cpu-apple-macosx12.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -framework AppKit "$src/UpdateTests.swift" -o "$box/mock-$cpu"
done
xcrun lipo -create "$box/mock-arm64" "$box/mock-x86_64" -output "$box/mock"
install -m 755 "$box/mock" "$app/Contents/MacOS/LinkBridgeConnect"
for bundle in "$app/Contents/Helpers/LinkBridge Import.app" "$app"; do
  for field in CFBundleVersion CFBundleShortVersionString; do
    /usr/libexec/PlistBuddy -c "Set :$field 0.0.1" "$bundle/Contents/Info.plist"
  done
  codesign --force --sign - --timestamp=none "$bundle"
done
"$app/Contents/MacOS/LinkBridgeConnect" "$dmg" "$version" "$digest"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" == "0.0.1" ]]
"$box/check" "$box" "$dmg" "$version" "$digest"
codesign --verify --strict --deep "$app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" == "$version" ]]
echo "PASS LinkBridge Connect native updater on $(uname -m)"
