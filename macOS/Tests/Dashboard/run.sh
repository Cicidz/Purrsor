#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
mkdir -p Local/Temp/Dashboard Local/Build/Dashboard
export TMPDIR="$PWD/Local/Temp/Dashboard/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path Local/Build/Dashboard/Cache -D DASHBOARD_TEST \
    Catio/CatPose.swift Catio/Metal/{InkFrame,InkRenderer}.swift \
    macOS/Sources/*.swift macOS/Tests/Dashboard/Verify.swift \
    -o Local/Build/Dashboard/Verify
Local/Build/Dashboard/Verify | tee Local/Temp/Dashboard/verify.log
