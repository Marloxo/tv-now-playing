<div align="center">

<img src="docs/icon.png" width="128" alt="TV Now Playing icon">

# TV Now Playing

**See and control what your Android TV is playing, right in your Mac's notch.**

[![Latest release](https://img.shields.io/github/v/release/marloxo/tv-now-playing?label=release)](https://github.com/marloxo/tv-now-playing/releases/latest)
![macOS 27+](https://img.shields.io/badge/macOS-27%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-black)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![Build](https://github.com/marloxo/tv-now-playing/actions/workflows/build.yml/badge.svg)](https://github.com/marloxo/tv-now-playing/actions/workflows/build.yml)

<img src="docs/demo.gif" width="720" alt="The island growing out of the notch, then pausing, playing and skipping 10 seconds">

<a href="https://github.com/marloxo/tv-now-playing/releases/latest/download/TV-Now-Playing.dmg"><img src="https://img.shields.io/badge/Download%20for%20macOS-TV--Now--Playing.dmg-black?style=for-the-badge&logo=apple" alt="Download for macOS"></a>

</div>

When your TV plays something, your Mac shows it the way it shows Spotify or a video in Chrome: in the
notch, in Control Center and on the media keys. Click the artwork and the island expands into a full
remote for the TV.

<p align="center">
  <img src="docs/notch.png" width="700" alt="The notch showing the TV's artwork and sound bars">
  <img src="docs/island.png" width="700" alt="The expanded island with artwork, title, progress and playback controls">
</p>

## Features

- **Any app on the TV:** YouTube, Nuvio, CloudStream and any other app that reports what it plays,
  with its own artwork, title, episode and real length.
- **Lives in the notch:** artwork and sound bars in the Dynamic Island, plus Now Playing in Control
  Center and the menu bar.
- **Expanding island:** click the artwork for the full view: progress with elapsed and remaining time,
  play/pause, skip 10 seconds back or forward, and turn off the TV.
- **Media keys work:** play, pause and skip from the keyboard or Control Center.
- **Open it on the Mac:** jump to the same title in the Nuvio Mac app, on IMDb or on Trakt (down to the
  episode), or find the YouTube video.
- **Stays while paused:** a paused title stays in the island; the × removes it, and it clears itself
  after 10 minutes paused.
- **Zero setup on the TV:** nothing to install there. It finds the TV on your network by itself and
  again when the TV's address changes.

## Requirements

- A Mac with a notch on Apple Silicon, running macOS 27 or later (tested on macOS 27.2)
- An Android TV, Google TV or Android TV box (tested on a Xiaomi TV Box, Android 11) on the same network
- adb: `brew install android-platform-tools`

## Install

### Homebrew

```
brew install --cask marloxo/tap/tv-now-playing
```

This also installs adb. Open TV Now Playing once (`open -a "TV Now Playing"`); after that it starts by
itself at every login.

### One command (no macOS warning)

```
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/Marloxo/tv-now-playing/main/scripts/get.sh)"
```

Downloads the latest release, installs it to `/Applications` and starts it. A download made with `curl`
isn't quarantined, so macOS shows no "unidentified developer" block. Read
[`scripts/get.sh`](scripts/get.sh) first if you like; it is short.

### Download

1. Download [TV-Now-Playing.dmg](https://github.com/marloxo/tv-now-playing/releases/latest/download/TV-Now-Playing.dmg),
   open it and drag **TV Now Playing** to **Applications**.
2. Install adb: `brew install android-platform-tools`
3. Optional: check the download with `shasum -a 256 TV-Now-Playing.dmg`; the hash is at the end of the
   release notes.
4. Clear the macOS block (see below), then open TV Now Playing once. After that it starts by itself at
   every login.

> [!IMPORTANT]
> The app isn't notarized by Apple (that needs a paid developer account), so macOS blocks a downloaded
> copy with an "unidentified developer" or "damaged" message. Clear it once with:
>
> ```
> xattr -dr com.apple.quarantine "/Applications/TV Now Playing.app"
> ```
>
> Or open it, dismiss the warning, then go to **System Settings > Privacy & Security** and click
> **Open Anyway**. Homebrew and the source install do this for you.

### Build from source

```
git clone https://github.com/marloxo/tv-now-playing.git
cd tv-now-playing
./scripts/install.sh
```

Needs Xcode or the Command Line Tools (`xcode-select --install`) for `swiftc`.

## Set up the TV

1. Turn on **Developer options**: Settings > Device Preferences > About, then select **Build** 7 times.
2. In Developer options, turn on **USB debugging** and **Network debugging** (names vary by maker).
3. Play something. The first time the Mac connects, the TV asks to allow debugging from this computer:
   choose **Always allow**.
4. Allow local network access if macOS asks.

It shows up in the notch within a few seconds. With several Android TVs on the network, pick one by its
network name:

```
defaults write local.tvnowplaying tvName "Living Room TV"
pkill -f Contents/MacOS/tvnowplaying
```

## Usage

- Play something on the TV: the artwork and sound bars appear in the notch.
- Click the artwork in the notch or in Control Center to expand the island.
- In the island: play/pause, skip 10 seconds, open the title on the Mac, × to remove it, ⏻ to turn
  off the TV. Click outside it or press Esc to close it.
- Your keyboard's play/pause key controls the TV while it is the active Now Playing item.

## Roadmap

- [x] Any app on the TV, with its own artwork and length
- [x] Expanding island with playback controls
- [x] Finds the TV by itself, Homebrew install
- [ ] Volume buttons for the TV in the island
- [ ] Pick the TV from a menu when there are several
- [ ] Built-in updates
- [ ] Settings window (paused timeout, hidden apps)

## How it works

```
Android TV                                   Mac
┌──────────────────────────┐    adb over    ┌───────────────────────────────┐
│ TvMedia (app_process)    │ ─── Wi-Fi ───> │ TV Now Playing.app            │
│ reads media sessions,    │  JSON / sec    │ MPNowPlayingInfoCenter,       │
│ artwork, length          │ <── commands ─ │ notch island, media keys      │
└──────────────────────────┘                └───────────────────────────────┘
```

A small Android program (`android/TvMedia.java`) runs on the TV over adb as the shell user, which may
read every app's media session. It prints the current title, position, length and artwork once a
second and takes play, pause and seek commands. The Mac app (`mac/TVNowPlaying.swift`) reads that
stream and publishes it to macOS Now Playing. The program is copied to the TV's temp folder each time
the Mac connects; nothing is installed on the TV.

macOS shows an app in the notch only while it outputs audio, so the Mac app plays inaudible noise
(about -100 dB) while a TV title is shown. That also keeps the Mac from sleeping on its own, which is
why a paused title clears after 10 minutes.

## Limits

- Needs macOS 27 or later on an Apple Silicon Mac with a notch. Tested on one Mac (macOS 27.2) and one
  TV box (Xiaomi, Android 11).
- Shows only what an app on the TV reports to Android's media session. An app that doesn't report
  anything doesn't show up.
- One TV at a time. With several on the network, choose one with the `defaults write` command above.
- No video: Android protects the video layer from capture.
- Not notarized by Apple (that needs a paid developer account); the app is ad-hoc signed.
- Needs Network debugging switched on on the TV, which any computer you approve can then use. See Security.

## Security

- The Mac connects with adb, which only works for computers you approve on the TV ("Always allow").
- A small program runs on the TV as the adb shell user, copied to its temp folder each time the Mac
  connects. It reads media sessions and sends play, pause and seek commands. It installs nothing.
- Package names the TV reports are checked against a strict pattern before they reach a shell command.
- The app has no analytics and no accounts. The only outside request is the Cinemeta lookup in Privacy.
- To revoke access, turn off Network debugging on the TV or choose "Revoke USB debugging authorizations"
  in Developer options.

## Privacy

- The Mac talks to the TV only, over your local network.
- For movies and shows from video apps, the title is sent to Stremio's public Cinemeta catalog
  (`v3-cinemeta.strem.io`) to look up its IMDb ID, so the Nuvio, IMDb and Trakt buttons open the right
  page. Nothing else leaves your network.

## FAQ

**Nothing shows up.** Check `adb connect <tv-ip>:5555` works from Terminal and that the TV allowed
this Mac. Then restart the app: `pkill -f Contents/MacOS/tvnowplaying`.

**The notch is empty for the first 20 seconds or so.** On a fresh install the app first has to find the
TV on your network. Give it about 20 seconds with the TV playing. If it never shows, see "Nothing shows
up" above.

**Spotify doesn't show.** On purpose: Spotify Connect already shows TV playback in the Mac's Spotify app.

**The island shows sound bars while paused.** macOS removes a paused item from the notch after a few
seconds, so the app reports paused titles as playing at speed 0. The expanded island shows the real state.

**Can I see the video itself?** No. Android protects the video layer from screen capture.

**Trakt opened the wrong show.** Trakt links are built from the title, so a show that shares its name
with another can open the other one.

## Uninstall

- Homebrew: `brew uninstall --cask tv-now-playing` (add `--zap` to also remove its settings and icons).
- Otherwise: run [`scripts/uninstall.sh`](scripts/uninstall.sh). It stops the app and removes it (from
  `/Applications` or `~/Applications`), its login item and its cached icons.

## Development

| Path | What it is |
|---|---|
| `mac/TVNowPlaying.swift` | The whole Mac app |
| `android/TvMedia.java` | The TV-side reader; `android/build.sh` rebuilds `tvmedia.dex` (needs a JDK and the Android SDK) |
| `mac/icon/` | The icon, drawn in code; `make-icon.sh` rebuilds `AppIcon.icns` |
| `scripts/` | `build.sh`, `install.sh`, `uninstall.sh`, `release.sh` (builds `dist/TV-Now-Playing.dmg`), `update-cask.sh` |

- Try the island without a TV: `open -a "TV Now Playing" --args --demo` (stop the running copy first);
  add `--tour` to have it press its own buttons, which is how `docs/demo.gif` was recorded.
- See what the TV reports: `adb shell CLASSPATH=/data/local/tmp/tvmedia.dex app_process / TvMedia dump`
- The built `tvmedia.dex` and `AppIcon.icns` are committed, so building the app needs only `swiftc`.

## Contributing

Issues and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). The bug report form asks
for the TV model, the app and the output of the `TvMedia dump` command above.

## Credits

- The app_process system-context approach comes from [scrcpy](https://github.com/Genymobile/scrcpy).
- Title lookups use Stremio's public Cinemeta catalog.

TV Now Playing is not affiliated with or endorsed by Apple, Google, YouTube, Nuvio, Trakt or Stremio.
Their names and trademarks belong to their owners.

## License

[MIT](LICENSE)
