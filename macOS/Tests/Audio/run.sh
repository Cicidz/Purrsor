#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out="$PWD/Local/Temp/CatioAudio"
mkdir -p "$out/Samples" Local/Build/CatioAudio
export TMPDIR="$out/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path Local/Build/CatioAudio/Cache -D DASHBOARD_TEST \
    Catio/CatPose.swift Catio/Metal/{InkFrame,InkRenderer}.swift \
    macOS/Sources/*.swift macOS/Tests/Audio/Verify.swift \
    -o Local/Build/CatioAudio/Verify
args=("$out/Samples")
if [[ $# -gt 0 ]]; then args+=("$1"); fi
Local/Build/CatioAudio/Verify "${args[@]}" | tee "$out/verify.log"
