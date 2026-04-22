#!/bin/sh
# Xcode Cloud runs this immediately after cloning the repo, before `xcodebuild`.
# The project.yml is the source of truth; CollabuteMobile.xcodeproj is .gitignored,
# so we regenerate it here.

set -euo pipefail

echo "--- Installing xcodegen via Homebrew"
brew install xcodegen

echo "--- Running xcodegen generate"
cd "$CI_PRIMARY_REPOSITORY_PATH"
xcodegen generate

echo "--- Done. Xcode project is ready at $(pwd)/CollabuteMobile.xcodeproj"
ls -la CollabuteMobile.xcodeproj/project.pbxproj
