#!/bin/sh
# Xcode Cloud runs this right after cloning, before xcodebuild.
# CollabuteMobile.xcodeproj is git-ignored and generated from project.yml.
# Xcode Cloud resolves Swift packages only from a committed Package.resolved,
# which bootstrap.sh copies into the generated project from Config/.
set -eu

cd "$CI_PRIMARY_REPOSITORY_PATH"

echo "--- Installing the pinned XcodeGen"
XCODEGEN=$(scripts/install-xcodegen.sh)
export XCODEGEN

echo "--- Generating CollabuteMobile.xcodeproj"
scripts/bootstrap.sh

ls -la CollabuteMobile.xcodeproj/project.pbxproj
