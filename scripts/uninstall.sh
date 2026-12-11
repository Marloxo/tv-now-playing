#!/bin/zsh
# Stops TV Now Playing and removes the app, its login item and its cached icons.
launchctl bootout gui/$(id -u)/local.tvnowplaying 2>/dev/null
pkill -f "Contents/MacOS/tvnowplaying" 2>/dev/null
rm -rf -- "/Applications/TV Now Playing.app" "$HOME/Applications/TV Now Playing.app" "$HOME/Library/Application Support/TV Now Playing"
rm -f -- "$HOME/Library/LaunchAgents/local.tvnowplaying.plist"
defaults delete local.tvnowplaying 2>/dev/null
echo "uninstalled"
