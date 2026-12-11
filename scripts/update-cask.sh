#!/bin/zsh
# Points the Homebrew cask at the latest release: run after the release workflow has uploaded the DMG.
# Usage: scripts/update-cask.sh [path to the homebrew-tap checkout]  (default: ../homebrew-tap)
set -e
cd ${0:A:h}/..
tap=${1:-../homebrew-tap}
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" mac/Info.plist)
tmp=$(mktemp -d)
curl -fsSL -o $tmp/TV-Now-Playing.dmg "https://github.com/marloxo/tv-now-playing/releases/download/v$version/TV-Now-Playing.dmg"
sha=$(shasum -a 256 $tmp/TV-Now-Playing.dmg | cut -d' ' -f1)
rm -rf -- $tmp
cask=$tap/Casks/tv-now-playing.rb
sed -i '' -e "s|^  version \".*\"|  version \"$version\"|" -e "s|^  sha256 \".*\"|  sha256 \"$sha\"|" $cask
git -C $tap add Casks/tv-now-playing.rb
git -C $tap commit -m "tv-now-playing $version"
git -C $tap push
echo "cask -> $version ($sha)"
