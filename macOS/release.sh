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
if [[ $# -gt 0 ]]; then
    [[ $# == 2 && "$1" == --sound-pack && "$2" == /* && -d "$2" ]] || exit 2
    name="Purrsor-$version-FullSound-macOS-universal.dmg"
fi
mkdir -p "$work/image" "$work/source"/{Catio/Metal,macOS/{Resources,Sources},docs}
cp Catio/CatPose.swift "$work/source/Catio/"
cp Catio/Metal/{InkFrame,InkRenderer}.swift "$work/source/Catio/Metal/"
cp macOS/Resources/Sleep.wav "$work/source/macOS/Resources/"
cp macOS/Sources/{CatioApp,CatioAudio,CursorInk,Dashboard,DesktopPose,Input,Language,Motion,Overlay,Updates}.swift "$work/source/macOS/Sources/"
cp macOS/build.sh macOS/sparkle.sh macOS/Info.plist "$work/source/macOS/"
cp docs/Cat.png "$work/source/docs/"
cd "$work/source"
PURRSOR_CACHE="$root/Local/Build" bash macOS/build.sh
app="$work/image/Purrsor.app"
ditto --norsrc --noextattr --noacl Artifacts/macOS/Purrsor.app "$app"
case "$(uname -m)" in
    arm64) other=x86_64 ;;
    x86_64) other=arm64 ;;
    *) echo 'Unsupported build host' >&2; exit 1 ;;
esac
swiftc -swift-version 5 -O -target "$other-apple-macosx14.0" -module-name Purrsor \
    -F "$app/Contents/Frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -module-cache-path "$work/Cache" -file-prefix-map "$PWD=." \
    Catio/CatPose.swift Catio/Metal/{InkFrame,InkRenderer}.swift macOS/Sources/*.swift -o "$work/Purrsor"
bin="$app/Contents/MacOS/Purrsor"
lipo -create Local/Build/Purrsor "$work/Purrsor" -output "$bin"
architectures=$(lipo -archs "$bin")
[[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]]
cp "$root/LICENSE" "$app/Contents/Resources/LICENSE.txt"
printf 'Purrsor v%s\nGPL-3.0-only\nSee Source.zip in this folder for the corresponding source.\n' "$version" > "$app/Contents/Resources/Source.txt"
# Ship the exact build inputs with offline copies, including unreleased builds.
mkdir -p "$work/source-archive/Purrsor/docs"
src="$work/source-archive/Purrsor"
cp -R Catio macOS "$src/"
cp "$root/LICENSE" "$src/"
cp "$root/macOS/release.sh" "$src/macOS/"
mkdir -p "$src/macOS/Tests"
cp "$root/macOS/Tests/Verify.swift" "$src/macOS/Tests/"
for suite in Audio Dashboard Pointer; do
    mkdir -p "$src/macOS/Tests/$suite"
    cp "$root/macOS/Tests/$suite"/{run.sh,Verify.swift} "$src/macOS/Tests/$suite/"
done
cp docs/Cat.png "$src/docs/"
(cd "$work/source-archive" && /usr/bin/zip -q -X -r "$app/Contents/Resources/Source.zip" Purrsor -x '*/.DS_Store')
if [[ $# == 2 ]]; then
    pack="$app/Contents/Resources/CatioSounds"
    mkdir "$pack"
    for clip in meow{1..4} mew{1..2} sleep web-{pat,pats,rub,drop,roll,purr,fall}; do
        file="$2/$clip.wav"
        [[ -f "$file" && ! -L "$file" && -s "$file" ]] || { echo "Missing sound: $clip"; exit 1; }
        /bin/cp -X "$file" "$pack/$clip.wav"
        cmp "$file" "$pack/$clip.wav"
    done
    (cd "$src" && bash macOS/Tests/Audio/run.sh "$app")
    printf 'The optional CatioSounds pack is separate from the source license.\n' >> "$app/Contents/Resources/Source.txt"
else
    test ! -e "$app/Contents/Resources/CatioSounds"
fi
codesign --force --sign - "$app"
codesign --verify --strict --all-architectures "$app"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Purrsor $version" \
    -srcfolder "$work/image" "$work/$name"
hdiutil verify -quiet "$work/$name"
cd "$root/Artifacts/macOS"
mv "$work/$name" "$name"
shasum -a 256 "$name" | tee "$name.sha256"
