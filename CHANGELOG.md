# Changelog

## 1.0.3

- Starting a second copy of the app now quits the older one, so Homebrew and DMG installs can't run side by side.
- `scripts/get.sh`: one-command install that needs no "Open Anyway" step.

## 1.0.2

- Download is now `TV-Now-Playing.dmg` (drag to Applications) with a fixed name, so
  `releases/latest/download/TV-Now-Playing.dmg` always gets the newest version.
- `--demo --tour` plays the island by itself; the README's demo GIF is recorded from it.
- `scripts/uninstall.sh` also removes a copy in `/Applications`.
- GitHub Actions check the build on every push; bug and feature forms.

## 1.0.1

- Install with Homebrew: `brew install --cask marloxo/tap/tv-now-playing` (installs adb too).
- The app now sets up its own login item on first launch, wherever it is installed.

## 1.0.0

First release.

- Shows what an Android TV plays in the Mac's notch, Control Center and menu bar, for any app on the TV
  with its own artwork, title and length.
- Expanding island: progress, play/pause, skip 10 seconds, open on the Mac (Nuvio, IMDb, Trakt,
  YouTube) and turn off the TV.
- Media keys and Control Center control the TV.
- Paused titles stay in the island until removed with × or after 10 minutes.
- Finds the TV on the network by itself and when its address changes.
- Spotify is left out: Spotify Connect already shows on the Mac.
- `--demo` mode to try the island without a TV.
