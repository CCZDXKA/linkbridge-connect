#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $# -eq 1 && "$1" == *.app ]]
src=$(cd "$(dirname "$0")" && pwd)
helper=$(cd "$1/Contents/Helpers/LinkBridge Import.app/Contents" && pwd)
test -x "$helper/MacOS/LinkBridgeImport"
test -x "$helper/MacOS/LinkBridgeToml"
version=$(node -p 'require(process.argv[1]).version' "$src/../../codex-plus-manager/package.json")
for field in CFBundleVersion CFBundleShortVersionString; do
  [[ "$(/usr/libexec/PlistBuddy -c "Print :$field" "$helper/Info.plist")" == "$version" ]]
done
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$helper/Info.plist")" == com.linkbridgecloud.connect.import ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$helper/Info.plist")" == linkbridgeconnect ]]
work=$(mktemp -d "${TMPDIR:-/tmp}/linkbridge-import-tests.XXXXXXXX")
work=$(cd "$work" && pwd -P)
mkdir "$work/home" "$work/fixtures"
(cd "$work/fixtures" && node "$src/../tests/Fixture.cjs")
# 正式应用只在沙箱运行状态查询，绝不访问真实钥匙串。其他测试使用仅存在于内存中的临时主密钥。
export HOME="$work/home" CODEX_PLUS_TEST_SANDBOX="$work"
unset CODEX_HOME
"$helper/MacOS/LinkBridgeImport" --status | node -e '
  const v=require("node:fs").readFileSync(0,"utf8")
  if(v!==JSON.stringify({webEnabled:false,active:false,canUndo:false,available:true}))process.exit(1)
'
test ! -e "$work/home/Library/Application Support/LinkBridgeCloud"
test ! -e "$work/home/.codex"
for bad in --unknown --web --disable --file --key --restore --restore-claude --profiles; do
  code=0
  "$helper/MacOS/LinkBridgeImport" "$bad" >"$work/invalid-output" 2>/dev/null || code=$?
  [[ "$code" == 2 && ! -s "$work/invalid-output" ]]
done
xcrun swiftc -parse-as-library -swift-version 5 -D IMPORT_TESTS \
  -target "$(uname -m)-apple-macosx12.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -framework Security "$src/Import.swift" "$src/Storage.swift" "$src/ClaudeDesktop.swift" "$src/SelfTest.swift" \
  -o "$work/ImportTests"
"$work/ImportTests" "$work" "$helper/MacOS/LinkBridgeToml"
xcrun swiftc -parse-as-library -swift-version 5 -D IMPORT_TESTS \
  -target "$(uname -m)-apple-macosx12.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -framework AppKit -framework Security -framework CoreServices \
  "$src/Import.swift" "$src/Storage.swift" "$src/ClaudeDesktop.swift" "$src/Application.swift" "$src/AssociationTests.swift" \
  -o "$work/AssociationTests"
"$work/AssociationTests" "$work"
