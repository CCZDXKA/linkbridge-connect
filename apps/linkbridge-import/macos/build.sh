#!/usr/bin/env bash
# 只组装内部导入应用，签名由外层打包器按从内至外顺序完成。
set -euo pipefail
umask 022
if [[ $# -lt 3 || $# -gt 4 ]]; then
  echo 'usage: build.sh OUTER.app LinkBridgeToml VERSION [universal|arm64|x86_64]' >&2
  exit 2
fi
src=$(cd "$(dirname "$0")" && pwd)
outer="$1"
toml="$2"
version="$3"
target="${4:-universal}"
[[ "$outer" == *.app && -d "$outer/Contents" && -f "$toml" && ! -L "$toml" ]]
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || { echo 'expected numeric bundle version' >&2; exit 2; }
case "$target" in
  universal) archs=(arm64 x86_64) ;;
  arm64|x86_64) archs=("$target") ;;
  *) echo "unknown architecture" >&2; exit 2 ;;
esac
helper="$outer/Contents/Helpers/LinkBridge Import.app/Contents"
mkdir -p "$helper/MacOS"
install -m 644 "$src/Info.plist" "$helper/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $version" "$helper/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$helper/Info.plist"
plutil -lint "$helper/Info.plist"
work=$(mktemp -d "${TMPDIR:-/tmp}/linkbridge-swift.XXXXXXXX")
bins=()
verify_arch() {
  local arch="$1" file="$2"
  case " $(xcrun lipo -archs "$file") " in
    *" $arch "*) return 0 ;;
    *) echo "missing $arch slice" >&2; return 1 ;;
  esac
}
for arch in "${archs[@]}"; do
  verify_arch "$arch" "$toml"
  xcrun swiftc -parse-as-library -swift-version 5 -O -target "$arch-apple-macosx12.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -framework AppKit -framework Security -framework CoreServices \
    "$src/Import.swift" "$src/Storage.swift" "$src/ClaudeDesktop.swift" "$src/Application.swift" \
    -o "$work/LinkBridgeImport-$arch"
  bins+=("$work/LinkBridgeImport-$arch")
done
if [[ "$target" == universal ]]; then
  xcrun lipo -create "${bins[@]}" -output "$helper/MacOS/LinkBridgeImport"
else
  install -m 755 "${bins[0]}" "$helper/MacOS/LinkBridgeImport"
fi
install -m 755 "$toml" "$helper/MacOS/LinkBridgeToml"
chmod 755 "$helper/MacOS/LinkBridgeImport"
for bin in LinkBridgeImport LinkBridgeToml; do
  for arch in "${archs[@]}"; do verify_arch "$arch" "$helper/MacOS/$bin"; done
done
