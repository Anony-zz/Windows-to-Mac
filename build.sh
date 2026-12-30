#!/bin/zsh
# Guide: ./build.sh [empty release directory]
set -euo pipefail
cd "${0:A:h}"
dest="${1:-$PWD/build}"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd)"
bundle="$dest/顺手.app"
if [[ -e "$bundle" ]]; then
  echo "目标已有顺手，请指定其他输出目录。"
  exit 1
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/顺手.app"
mkdir -p "$tmp/Pinch.iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun swift Icon.swift "$tmp/Pinch.iconset" "$app/Contents/Resources"
iconutil -c icns "$tmp/Pinch.iconset" -o "$app/Contents/Resources/Pinch.icns"
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -O -whole-module-optimization -target "$arch-apple-macos14.0" Sources/*.swift -o "$tmp/$arch"
done
bin="$app/Contents/MacOS/顺手"
xcrun lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$bin"
archs="$(xcrun lipo -archs "$bin")"
echo "Architectures: $archs"
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
codesign --force --sign - --options runtime --timestamp=none "$app"
ditto --norsrc --noextattr "$app" "$bundle"
codesign --verify --all-architectures --strict --verbose=2 "$bundle"
echo "$bundle"
