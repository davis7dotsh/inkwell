#!/usr/bin/env bash
# Release build → build/dist/Inkwell.zip (drag the .app into /Applications).
set -euo pipefail
cd "$(dirname "$0")/.."
DERIVED=build/dd-release scripts/build.sh Release
rm -rf build/dist && mkdir -p build/dist
ditto -c -k --keepParent build/dd-release/Build/Products/Release/Inkwell.app build/dist/Inkwell.zip
echo "packaged: build/dist/Inkwell.zip ($(du -h build/dist/Inkwell.zip | cut -f1))"
