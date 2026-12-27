#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
mkdir -p Local/Temp/Pointer Local/Build/Pointer
export TMPDIR="$PWD/Local/Temp/Pointer/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path Local/Build/Pointer/Cache -D DASHBOARD_TEST \
    Catio/CatPose.swift Catio/Metal/{InkFrame,InkRenderer}.swift \
    macOS/Sources/*.swift macOS/Tests/Pointer/Verify.swift \
    -o Local/Build/Pointer/Verify
Local/Build/Pointer/Verify | tee Local/Temp/Pointer/verify.log
