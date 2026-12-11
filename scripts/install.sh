#!/bin/zsh
# Builds the app (or uses the one in the release zip), copies it to ~/Applications and starts it.
# The app then starts itself at every login.
set -e
cd ${0:A:h}/..
app="$HOME/Applications/TV Now Playing.app"

found=
for f in /opt/homebrew/bin/adb /usr/local/bin/adb ${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb; do if [[ -x $f ]]; then found=1; fi; done
[[ -n $found ]] || echo "warning: adb not found; install it with: brew install android-platform-tools" >&2

# the release zip ships the built app next to scripts/; a source checkout builds it
if [[ -d "TV Now Playing.app" ]]; then src="$PWD/TV Now Playing.app"; else src=$(./scripts/build.sh | tail -1); fi
launchctl bootout gui/$(id -u)/local.tvnowplaying 2>/dev/null || true
pkill -f "Contents/MacOS/tvnowplaying" 2>/dev/null || true
mkdir -p "${app:h}"
rm -rf -- "$app"
cp -R "$src" "$app"
xattr -dr com.apple.quarantine "$app" 2>/dev/null || true # downloaded builds are ad-hoc signed, not notarized

# the app writes and loads its own login item the first time it runs
open "$app"
echo "installed: $app (starts at login)"
