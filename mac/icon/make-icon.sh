#!/bin/zsh
# Renders draw-icon.swift at every macOS icon size and builds AppIcon.icns next to it.
set -e
cd ${0:A:h}
set=$(mktemp -d)/AppIcon.iconset
mkdir -p $set
swiftc -O -o ${set:h}/draw draw-icon.swift
for s in 16 32 128 256 512; do
  ${set:h}/draw $set/icon_${s}x${s}.png $s
  ${set:h}/draw $set/icon_${s}x${s}@2x.png $((s * 2))
done
iconutil -c icns -o AppIcon.icns $set
rm -rf -- ${set:h}
echo "built mac/icon/AppIcon.icns"
