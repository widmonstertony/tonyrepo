#!/bin/sh
set -eu
cd "$(dirname "$0")"
out="${1:?specify an absolute output directory}"
mkdir -p "$out"
for name in TonyVolumeSettings TonySpeedSettings; do
  volume=0
  if [ "$name" = TonyVolumeSettings ]; then volume=1; fi
  xcrun --sdk iphoneos clang -arch arm64 -arch arm64e -miphoneos-version-min=16.0 \
    -DVOLUME=$volume -fobjc-arc -Os -Wall -Werror -bundle -framework Foundation Settings.m -o "$out/$name"
  codesign -f -s - "$out/$name"
  codesign --verify --strict "$out/$name"
done
