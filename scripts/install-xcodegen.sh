#!/bin/sh
# Installs the pinned XcodeGen release into build/tools/ and prints the path
# of its binary. CI and Xcode Cloud use this instead of an unpinned Homebrew
# install, so every machine generates the same project.
set -eu

version="2.46.0"
sha256="4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806"

repo_root=$(cd "$(dirname "$0")/.." && pwd)
dest="$repo_root/build/tools/xcodegen-$version"
binary="$dest/xcodegen/bin/xcodegen"

if [ ! -x "$binary" ]; then
  mkdir -p "$dest"
  archive="$dest/xcodegen.zip"
  curl -fsSL --retry 3 -o "$archive" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
  actual=$(shasum -a 256 "$archive" | cut -d ' ' -f 1)
  if [ "$actual" != "$sha256" ]; then
    echo "error: xcodegen.zip checksum mismatch (got $actual)" >&2
    rm -f "$archive"
    exit 1
  fi
  unzip -q -o "$archive" -d "$dest"
  rm -f "$archive"
fi

echo "$binary"
