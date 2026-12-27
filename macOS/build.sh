#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Local/Temp Local/Build Artifacts/macOS
export TMPDIR="$PWD/Local/Temp/"
app="$PWD/Artifacts/macOS/Purrsor.app"
shared=(Catio/CatPose.swift Catio/Metal/InkFrame.swift Catio/Metal/InkRenderer.swift)
sources=(macOS/Sources/*.swift)
flags=(-swift-version 5 -module-cache-path "$PWD/Local/Build/ModuleCache" -target "$(uname -m)-apple-macosx14.0")
if [[ "${1:-}" == test ]]; then
    swiftc "${flags[@]}" "${shared[@]}" macOS/Sources/{CursorInk,Motion,DesktopPose,Overlay,Input}.swift macOS/Tests/*.swift -o Local/Build/Verify
    Local/Build/Verify
    exit
fi
source macOS/sparkle.sh
swiftc "${flags[@]}" "${sparkleFlags[@]}" -O "${shared[@]}" "${sources[@]}" -o Local/Build/Purrsor
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp macOS/Resources/Sleep.wav "$app/Contents/Resources/Sleep.wav"
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
cp macOS/Info.plist "$app/Contents/"
cp Local/Build/Purrsor "$app/Contents/MacOS/"
if [[ -f docs/Cat.png ]]; then
    cp docs/Cat.png "$app/Contents/Resources/CatStatus.png"
    icons=Local/Build/Purrsor.iconset
    mkdir -p "$icons"
    for n in 16 32 128 256 512; do
        sips -z "$n" "$n" docs/Cat.png --out "$icons/icon_${n}x${n}.png" >/dev/null
        sips -z "$((2*n))" "$((2*n))" docs/Cat.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
    done
    iconutil -c icns "$icons" -o "$app/Contents/Resources/Purrsor.icns"
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string Purrsor.icns' "$app/Contents/Info.plist"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
