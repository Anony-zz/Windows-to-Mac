#!/bin/zsh
# Build a read-only disk image. Does not upload or install anything.
set -euo pipefail
cd "${0:A:h}"
dest="${1:-$PWD/release}"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd)"
out="$dest/$(date +%Y%m%d) 顺手安装包.dmg"
if [[ -e "$out" ]]; then echo "同名文件已存在，请换一个输出目录。"; exit 1; fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
./build.sh "$tmp/stage"
ln -s /Applications "$tmp/stage/Applications"
cp 安装与使用.txt "$tmp/stage/安装与使用.txt"
hdiutil create -quiet -fs HFS+ -format UDZO -volname 顺手 -srcfolder "$tmp/stage" "$out"
hdiutil verify "$out"
echo "$out"
