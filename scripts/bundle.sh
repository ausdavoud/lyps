#!/bin/zsh
# Builds Lyps.app for Apple Silicon and Intel.
set -euo pipefail
cd "${0:A:h}/.."

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release --product Lyps $ARCHS
BIN=$(swift build -c release $ARCHS --show-bin-path)

APP=build/Lyps.app
rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources $APP/Contents/Frameworks
cp "$BIN/Lyps" $APP/Contents/MacOS/Lyps
cp Resources/Info.plist $APP/Contents/Info.plist
cp Resources/AppIcon.icns $APP/Contents/Resources/AppIcon.icns
cp LICENSE $APP/Contents/Resources/LICENSE

# The system's perl, which loads this, runs as arm64e on Apple Silicon.
BRIDGE=$APP/Contents/Frameworks/PlayerBridge.dylib
clang -fobjc-arc -Os -Wall -Werror -dynamiclib -framework Foundation -mmacosx-version-min=26.0 \
  -arch arm64e -arch arm64 -arch x86_64 -o $BRIDGE Sources/Bridge/PlayerBridge.m
codesign --force --sign - $BRIDGE

# A free local signature, which Apple Silicon requires. Fine for this Mac; downloads aren't notarized.
codesign --force --sign - $APP
echo "$PWD/$APP"
