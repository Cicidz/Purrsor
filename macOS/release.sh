#!/bin/bash
# Build a locally signed universal disk image. Does not upload or notarize.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Local/Build Local/Temp Artifacts/macOS
export TMPDIR="$PWD/Local/Temp/"
root="$PWD"
work="$(mktemp -d "$PWD/Local/Build/Release.XXXXXX")"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' macOS/Info.plist)
name="Purrsor-$version-macOS-universal.dmg"
mkdir -p "$work/source/macOS" "$work/source/docs" "$work/image"
cp -R Catio "$work/source/"
cp -R macOS/Sources macOS/build.sh macOS/Info.plist "$work/source/macOS/"
cp docs/Cat.png "$work/source/docs/"
cd "$work/source"
bash macOS/build.sh
app="$work/image/Purrsor.app"
ditto --norsrc --noextattr --noacl Artifacts/macOS/Purrsor.app "$app"
case "$(uname -m)" in
    arm64) other=x86_64 ;;
    x86_64) other=arm64 ;;
    *) echo 'Unsupported build host' >&2; exit 1 ;;
esac
swiftc -swift-version 5 -O -target "$other-apple-macosx14.0" -module-name Purrsor \
    -module-cache-path "$work/Cache" -file-prefix-map "$PWD=." \
    Catio/CatPose.swift Catio/Metal/{InkFrame,InkRenderer}.swift macOS/Sources/*.swift -o "$work/Purrsor"
bin="$app/Contents/MacOS/Purrsor"
lipo -create Local/Build/Purrsor "$work/Purrsor" -output "$bin"
architectures=$(lipo -archs "$bin")
[[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]]
cp "$root/LICENSE" "$app/Contents/Resources/LICENSE.txt"
printf 'Purrsor v%s\nhttps://github.com/Cicidz/Purrsor/tree/v%s\nGPL-3.0-only\n' "$version" "$version" > "$app/Contents/Resources/Source.txt"
codesign --force --sign - "$app"
codesign --verify --strict --all-architectures "$app"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Purrsor $version" \
    -srcfolder "$work/image" "$work/$name"
hdiutil verify -quiet "$work/$name"
cd "$root/Artifacts/macOS"
mv "$work/$name" "$name"
shasum -a 256 "$name" | tee "$name.sha256"
