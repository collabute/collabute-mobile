#!/bin/bash
# Builds the app for the simulator, then runs `xcodebuild test` for every
# local package that has a Tests directory. Runs every package even when one
# fails, and exits non-zero if the build or any package failed.
#
# Environment:
#   DESTINATION        xcodebuild destination (default: newest available iPhone simulator)
#   DERIVED_DATA_PATH  default: build/DerivedData
#   JOBS               parallel build jobs (default: all cores)
#   RESULTS_DIR        where .xcresult bundles go (default: build/test-results)
#   SKIP_GENERATE=1    reuse the existing CollabuteMobile.xcodeproj
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

derived_data="${DERIVED_DATA_PATH:-$repo_root/build/DerivedData}"
results_dir="${RESULTS_DIR:-$repo_root/build/test-results}"
jobs="${JOBS:-$(sysctl -n hw.ncpu)}"

if [ -z "${DESTINATION:-}" ]; then
  udid=$(xcrun simctl list devices available --json | /usr/bin/python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else None
best = None
for runtime, entries in devices.items():
    v = version(runtime)
    if v is None:
        continue
    for d in entries:
        if d.get("isAvailable") and d["name"].startswith("iPhone"):
            if best is None or v > best[0]:
                best = (v, d["udid"])
            break
print(best[1] if best else "")
')
  if [ -z "$udid" ]; then
    echo "error: no available iPhone simulator; set DESTINATION" >&2
    exit 1
  fi
  DESTINATION="platform=iOS Simulator,id=$udid"
fi
echo "Destination: $DESTINATION"
xcodebuild -version

if [ "${SKIP_GENERATE:-0}" != "1" ]; then
  scripts/bootstrap.sh
fi

rm -rf "$results_dir"
mkdir -p "$results_dir"
failures=()

echo "--- Building CollabuteMobile (Debug, simulator)"
if ! xcodebuild build \
    -project CollabuteMobile.xcodeproj \
    -scheme CollabuteMobile \
    -configuration Debug \
    -destination "$DESTINATION" \
    -derivedDataPath "$derived_data" \
    -disableAutomaticPackageResolution \
    -jobs "$jobs" \
    -quiet; then
  failures+=("CollabuteMobile build")
fi

echo "--- Building CollabuteWatch (Debug, watchOS simulator)"
if ! xcodebuild build \
    -project CollabuteMobile.xcodeproj \
    -scheme CollabuteWatch \
    -configuration Debug \
    -destination "generic/platform=watchOS Simulator" \
    -derivedDataPath "$derived_data" \
    -disableAutomaticPackageResolution \
    -jobs "$jobs" \
    -quiet; then
  failures+=("CollabuteWatch build")
fi

for tests_dir in Packages/*/Tests; do
  [ -d "$tests_dir" ] || continue
  package_dir=$(dirname "$tests_dir")
  package=$(basename "$package_dir")
  echo "--- Testing $package"
  # Pin the package to the app's lockfile and reuse the app build's checkouts,
  # so package tests neither re-resolve versions nor fetch from GitHub.
  cp Config/Package.resolved "$package_dir/Package.resolved"
  # Multi-product Swift packages expose their test targets on "<Pkg>-Package".
  scheme="$package"
  if [ "$(grep -c '\.library(' "$package_dir/Package.swift")" -gt 1 ]; then
    scheme="${package}-Package"
  fi
  if ! (cd "$package_dir" && xcodebuild test \
      -scheme "$scheme" \
      -destination "$DESTINATION" \
      -derivedDataPath "$derived_data-tests" \
      -clonedSourcePackagesDirPath "$derived_data/SourcePackages" \
      -disableAutomaticPackageResolution \
      -resultBundlePath "$results_dir/$package.xcresult" \
      -jobs "$jobs" \
      -quiet); then
    failures+=("$package tests")
  fi
done

if [ ${#failures[@]} -gt 0 ]; then
  echo "Failed: ${failures[*]}" >&2
  exit 1
fi
echo "All builds and tests passed."
