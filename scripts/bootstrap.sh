#!/bin/sh
# Generates CollabuteMobile.xcodeproj from project.yml and pins the SwiftPM
# dependencies to Config/Package.resolved.
#
#   scripts/bootstrap.sh                 generate the project
#   scripts/bootstrap.sh --update-lock   re-resolve packages and rewrite
#                                        Config/Package.resolved
#
# Set XCODEGEN to a binary path to skip the lookup (CI passes the pinned one).
set -eu

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

xcodegen_bin="${XCODEGEN:-$(command -v xcodegen || true)}"
if [ -z "$xcodegen_bin" ]; then
  echo "error: xcodegen not found. Install it (brew install xcodegen) or run scripts/install-xcodegen.sh and set XCODEGEN." >&2
  exit 1
fi

"$xcodegen_bin" generate --quiet

resolved_dir="CollabuteMobile.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$resolved_dir"

if [ "${1:-}" = "--update-lock" ]; then
  rm -f "$resolved_dir/Package.resolved"
  xcodebuild -resolvePackageDependencies -project CollabuteMobile.xcodeproj -scheme CollabuteMobile >/dev/null
  cp "$resolved_dir/Package.resolved" Config/Package.resolved
  echo "Updated Config/Package.resolved"
  exit 0
fi

cp Config/Package.resolved "$resolved_dir/Package.resolved"
