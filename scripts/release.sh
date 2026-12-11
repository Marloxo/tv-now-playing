#!/bin/zsh
# Builds the app and packs dist/TV-Now-Playing-<version>.zip (app, install and uninstall scripts) for a GitHub release.
set -e
cd ${0:A:h}/..
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" mac/Info.plist)
app=$(./scripts/build.sh | tail -1)
stage=$(mktemp -d)/TV-Now-Playing-$version
mkdir -p $stage/scripts
cp -R "$app" $stage/
cp scripts/install.sh scripts/uninstall.sh $stage/scripts/
cp README.md LICENSE $stage/
mkdir -p dist
rm -f dist/TV-Now-Playing-$version.zip
(cd ${stage:h} && ditto -c -k --norsrc --noextattr --keepParent TV-Now-Playing-$version $OLDPWD/dist/TV-Now-Playing-$version.zip)
rm -rf -- ${stage:h}
shasum -a 256 dist/TV-Now-Playing-$version.zip
