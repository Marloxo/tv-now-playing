#!/bin/zsh
# Builds build/TV Now Playing.app from the sources (Swift app, committed TV reader and icon).
set -e
cd ${0:A:h}/..
command -v swiftc >/dev/null || { echo "swiftc not found: install Xcode or the Command Line Tools (xcode-select --install)" >&2; exit 1; }
app="build/TV Now Playing.app"
rm -rf -- "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp mac/Info.plist "$app/Contents/Info.plist"
cp android/tvmedia.dex "$app/Contents/Resources/tvmedia.dex"
cp mac/icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
swiftc -O -o "$app/Contents/MacOS/tvnowplaying" mac/TVNowPlaying.swift
codesign -s - --force "$app" 2>/dev/null
echo "$PWD/$app"
