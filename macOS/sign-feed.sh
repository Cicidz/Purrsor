#!/bin/bash
# Usage: bash macOS/sign-feed.sh /absolute/path/to/final.dmg /path/to/Sparkle/bin
# Sign the exact bytes served by the release. Only the public key is in Git.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 2 && -f "$1" && "$1" == /* && -x "$2/sign_update" && -x "$2/generate_keys" ]] || exit 2
mkdir -p Local/Temp
work=$(mktemp -d "$PWD/Local/Temp/Feed.XXXXXX")
export TMPDIR="$work/"
dmg=$1
tools=$2
account=com.cicidz.CatioCursor
readPlist() { plutil -extract "$1" raw "$2"; }
version=$(readPlist CFBundleShortVersionString macOS/Info.plist)
build=$(readPlist CFBundleVersion macOS/Info.plist)
key=$(readPlist SUPublicEDKey macOS/Info.plist)
[[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ && "$build" =~ ^[1-9][0-9]*$ ]]
test "$key" = "$("$tools/generate_keys" --account "$account" -p)"
test "$(basename "$dmg")" = "Purrsor-$version-macOS-universal.dmg"
hdiutil verify -quiet "$dmg"
mkdir "$work/mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$dmg" >/dev/null
trap 'hdiutil detach "$work/mount" >/dev/null' EXIT
app="$work/mount/Purrsor.app"
codesign --verify --all-architectures --deep --strict "$app"
for field in CFBundleVersion CFBundleShortVersionString SUPublicEDKey CFBundleIdentifier SUFeedURL; do
    test "$(readPlist "$field" "$app/Contents/Info.plist")" = "$(readPlist "$field" macOS/Info.plist)"
done
test "$(readPlist CFBundleIdentifier macOS/Info.plist)" = "$account"
hdiutil detach "$work/mount" >/dev/null
trap - EXIT
signature=$("$tools/sign_update" --account "$account" "$dmg")
url="https://github.com/Cicidz/Purrsor/releases/download/v$version/$(basename "$dmg")"
cat > "$work/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Purrsor</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <item>
      <title>Purrsor $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$url" type="application/octet-stream" $signature />
    </item>
  </channel>
</rss>
XML
"$tools/sign_update" --account "$account" "$work/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$work/appcast.xml"
cp "$work/appcast.xml" appcast.xml
