#!/bin/zsh
# Builds the app and packs dist/TV-Now-Playing.dmg (the app and an Applications shortcut) for a GitHub release.
# The file name has no version, so releases/latest/download/TV-Now-Playing.dmg always gets the newest one.
set -e
cd ${0:A:h}/..
app=$(./scripts/build.sh | tail -1)
stage=$(mktemp -d)
cp -R "$app" $stage/
ln -s /Applications $stage/Applications
mkdir -p dist
rm -f dist/TV-Now-Playing.dmg
hdiutil create -quiet -volname "TV Now Playing" -srcfolder $stage -fs HFS+ -format UDZO -ov dist/TV-Now-Playing.dmg
rm -rf -- $stage
shasum -a 256 dist/TV-Now-Playing.dmg
