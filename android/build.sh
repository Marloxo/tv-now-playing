#!/bin/zsh
# Rebuilds android/tvmedia.dex from TvMedia.java. Needs a JDK and the Android SDK (platform 34 and build-tools).
# Only needed after changing TvMedia.java: install.sh uses the committed tvmedia.dex.
set -e
cd ${0:A:h}
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
jar=$sdk/platforms/android-34/android.jar
d8=$(print -l $sdk/build-tools/*/d8(N) | tail -1); [[ -n $d8 ]] || d8=$(command -v d8 || true)
javac=${JAVA_HOME:+$JAVA_HOME/bin/}javac
[[ -f $jar && -n $d8 ]] || { echo "Android SDK platform 34 and build-tools are needed in $sdk" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
$javac --release 8 -cp $jar -d $tmp TvMedia.java
$d8 --min-api 30 --lib $jar --output $tmp $tmp/*.class
mv $tmp/classes.dex tvmedia.dex
echo "built android/tvmedia.dex"
