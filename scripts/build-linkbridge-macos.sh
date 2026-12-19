#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
umask 022
cd "$(dirname "$0")/.."
version=$(node -p "require('./apps/codex-plus-manager/package.json').version")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$(uname -s)" == Darwin ]]
export MACOSX_DEPLOYMENT_TARGET=12.0 CARGO_PROFILE_RELEASE_OPT_LEVEL=1
out="$PWD/dist/macos"
mkdir -p "$out"
work=$(mktemp -d "$out/build.XXXXXXXX")
native=${1:-"$work/native"}
if [[ $# == 0 ]]; then
  npm --prefix apps/codex-plus-manager ci --ignore-scripts --no-fund --no-audit
  npm --prefix apps/codex-plus-manager run vite:build
  for cpu in aarch64 x86_64; do
    target="$cpu-apple-darwin"
    cargo build --release --locked --target "$target" --target-dir target -p codex-plus-manager --bin codex-plus-plus
    cargo build --release --locked --target "$target" --target-dir target --manifest-path apps/linkbridge-import/toml/Cargo.toml
    mkdir -p "$native/$cpu"
    cp "target/$target/release/codex-plus-plus" "target/$target/release/linkbridge-toml" "$native/$cpu/"
    (cd "$native/$cpu" && shasum -a 256 codex-plus-plus linkbridge-toml > SHA256SUMS)
  done
fi
for cpu in aarch64 x86_64; do
  (cd "$native/$cpu" && shasum -a 256 -c SHA256SUMS)
done
stage="$work/stage"
app="$stage/LinkBridge Connect.app"
contents="$app/Contents"
main="$contents/MacOS/LinkBridgeConnect"
helper="$contents/Helpers/LinkBridge Import.app"
updater="$contents/Helpers/LinkBridgeUpdate"
mkdir -p "$contents/MacOS" "$contents/Resources"
fat() {
  xcrun lipo -create "$native/aarch64/$1" "$native/x86_64/$1" -output "$2"
  chmod 755 "$2"
  xcrun lipo "$2" -verify_arch arm64 x86_64
}
fat codex-plus-plus "$main"
fat linkbridge-toml "$work/toml"
iconset="$work/Connect.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    dim=$((size * scale))
    suffix=""
    if [[ $scale == 2 ]]; then suffix="@2x"; fi
    sips -z "$dim" "$dim" apps/codex-plus-manager/src-tauri/icons/icon.png --out "$iconset/icon_${size}x${size}$suffix.png" >/dev/null
  done
done
iconutil -c icns "$iconset" -o "$contents/Resources/Connect.icns"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDisplayName</key><string>LinkBridge Connect</string>
<key>CFBundleName</key><string>LinkBridge Connect</string>
<key>CFBundleIdentifier</key><string>com.linkbridgecloud.connect</string>
<key>CFBundleExecutable</key><string>LinkBridgeConnect</string>
<key>CFBundleIconFile</key><string>Connect.icns</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CodexPlusUnifiedApp</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>LSMinimumSystemVersion</key><string>$MACOSX_DEPLOYMENT_TARGET</string>
<key>NSMicrophoneUsageDescription</key><string>在你启用语音功能时使用麦克风。</string>
</dict></plist>
PLIST
plutil -lint "$contents/Info.plist"
cp LICENSE LINKBRIDGE.md DEPENDENCY-NOTICES.txt "$contents/Resources/"
bash apps/linkbridge-import/macos/build.sh "$app" "$work/toml" "$version" universal
for cpu in arm64 x86_64; do
  xcrun swiftc -parse-as-library -swift-version 5 -O -target "$cpu-apple-macosx12.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" -framework AppKit -framework CryptoKit \
    apps/codex-plus-manager/src-tauri/src/linkbridge_update/macos/Update.swift -o "$work/update-$cpu"
done
xcrun lipo -create "$work/update-arm64" "$work/update-x86_64" -output "$updater"
chmod 755 "$updater"
for binary in "$helper/Contents/MacOS/LinkBridgeToml" "$helper/Contents/MacOS/LinkBridgeImport" "$updater" "$main"; do
  xcrun lipo "$binary" -verify_arch arm64 x86_64
  xcrun lipo -info "$binary"
done
for binary in "$helper/Contents/MacOS/LinkBridgeToml" "$helper" "$updater" "$app"; do
  codesign --force --sign - --timestamp=none "$binary"
  codesign --verify --strict --verbose=2 "$binary"
done
codesign --verify --deep --strict "$app"
bash apps/linkbridge-import/macos/test.sh "$app"
ln -s /Applications "$stage/Applications"
filename="LinkBridge-Connect-$version-mac-universal.dmg"
test ! -e "$out/$filename"
hdiutil create -volname 'LinkBridge Connect' -srcfolder "$stage" -fs HFS+ -format UDZO "$work/$filename"
hdiutil verify "$work/$filename"
mount="$work/mounted"
mkdir "$mount"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$work/$filename"
trap 'hdiutil detach "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --deep --strict "$mount/LinkBridge Connect.app"
ditto "$mount/LinkBridge Connect.app" "$work/LinkBridge Connect.app"
codesign --verify --deep --strict "$work/LinkBridge Connect.app"
cmp "$main" "$work/LinkBridge Connect.app/Contents/MacOS/LinkBridgeConnect"
hdiutil detach "$mount"
trap - EXIT
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  # 仅在新建的托管 Mac 上试启动，避免启动本机已安装的用户实例。
  box=$(mktemp -d "$work/smoke.XXXXXXXX")
  mkdir "$box/home"
  HOME="$box/home" CODEX_PLUS_TEST_SANDBOX="$box" "$work/LinkBridge Connect.app/Contents/MacOS/LinkBridgeConnect" >"$work/smoke.log" 2>&1 &
  pid=$!
  sleep 10
  if ! kill -0 "$pid"; then tail -30 "$work/smoke.log"; exit 1; fi
  kill -TERM "$pid"
  wait "$pid" || test $? = 143
  echo "Application started on $(uname -m)"
fi
mv "$work/$filename" "$out/$filename"
(cd "$out" && shasum -a 256 "$filename" | tee "$filename.sha256")
