#!/bin/bash
# Sourced by the native and universal builds. Only the pinned archive is cached.
sparkleVersion=2.11.1
sparkleSHA=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
cache="${PURRSOR_CACHE:-$PWD/Local/Build}"
mkdir -p "$cache"
archive="$cache/Sparkle-$sparkleVersion.tar.xz"
if [[ ! -f "$archive" ]]; then
    download=$(mktemp "$cache/SparkleDownload.XXXXXX")
    curl -fLsS --proto '=https' --retry 2 --max-time 300 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$sparkleVersion/Sparkle-$sparkleVersion.tar.xz" -o "$download"
    echo "$sparkleSHA  $download" | shasum -a 256 -c - || exit 1
    mv "$download" "$archive"
fi
echo "$sparkleSHA  $archive" | shasum -a 256 -c - || exit 1
sparkle=$(mktemp -d "$PWD/Local/Build/Sparkle.XXXXXX")
tar -xf "$archive" -C "$sparkle" ./Sparkle.framework ./LICENSE
codesign --verify --strict --deep "$sparkle/Sparkle.framework"
sparkleFlags=(-F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
