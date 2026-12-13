#!/bin/zsh
# One-step install: downloads the latest release, puts the app in /Applications and starts it.
# curl does not mark the download as quarantined, so macOS shows no "unidentified developer" block.
#   /bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/Marloxo/tv-now-playing/main/scripts/get.sh)"
set -e
tmp=$(mktemp -d)
trap 'hdiutil detach -quiet "$tmp/mnt" 2>/dev/null; rm -rf -- "$tmp"' EXIT
curl -fsSL -o "$tmp/app.dmg" https://github.com/Marloxo/tv-now-playing/releases/latest/download/TV-Now-Playing.dmg
mkdir "$tmp/mnt"
hdiutil attach -nobrowse -readonly -quiet -mountpoint "$tmp/mnt" "$tmp/app.dmg"
launchctl bootout gui/$(id -u)/local.tvnowplaying 2>/dev/null || true
pkill -f "Contents/MacOS/tvnowplaying" 2>/dev/null || true
app="/Applications/TV Now Playing.app"
rm -rf -- "$app"
ditto "$tmp/mnt/TV Now Playing.app" "$app"
xattr -dr com.apple.quarantine "$app" 2>/dev/null || true
command -v adb >/dev/null || [[ -x /opt/homebrew/bin/adb ]] || echo "adb not found: install it with  brew install android-platform-tools" >&2
open "$app"
echo "installed: $app (starts at login)"
