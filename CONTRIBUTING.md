# Contributing

Thanks for helping. Bug reports and pull requests are welcome.

## Reporting a bug

Use the bug report form. The most useful thing to include is the output of the `TvMedia dump` command
(see Development in the README) while the app is playing on the TV, plus the TV model and the app.

## Making a change

1. Build and run: `./scripts/build.sh`, then `open "build/TV Now Playing.app"` (stop the installed copy
   first with `launchctl bootout gui/$(id -u)/local.tvnowplaying`).
2. No TV handy? `open "build/TV Now Playing.app" --args --demo` shows a sample title.
3. Changes to `android/TvMedia.java` need `android/build.sh` to rebuild `android/tvmedia.dex`; commit both.
4. Keep pull requests small and describe what you tested on a real TV.

## Releasing (maintainers)

1. Bump `CFBundleShortVersionString` in `mac/Info.plist` and add a CHANGELOG entry.
2. Tag and push: `git tag vX.Y.Z && git push origin vX.Y.Z`. The Release workflow builds and uploads
   `TV-Now-Playing.dmg`.
3. Run `scripts/update-cask.sh` to point the Homebrew cask at it.
