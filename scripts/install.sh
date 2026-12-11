#!/bin/zsh
# Builds the app, copies it to ~/Applications and starts it at every login.
set -e
cd ${0:A:h}/..
app="$HOME/Applications/TV Now Playing.app"
agent="$HOME/Library/LaunchAgents/local.tvnowplaying.plist"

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

mkdir -p "${agent:h}"
cat > "$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.tvnowplaying</string>
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-W</string><string>$app</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
</dict></plist>
PLIST
launchctl bootstrap gui/$(id -u) "$agent"
echo "installed: $app (starts at login)"
