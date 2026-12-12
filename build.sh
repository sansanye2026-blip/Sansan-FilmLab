#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
E="$ROOT/Vendor/engine"
B="$ROOT/Build"
DEST="${FILMLAB_APP_PATH:-$ROOT/Sansan FilmLab.app}"
mkdir -p "$(dirname "$DEST")"
BUILD_STAGE=$(mktemp -d "$(dirname "$DEST")/.filmlab-build.XXXXXX")
trap 'rm -rf "$BUILD_STAGE"' EXIT
APP="$BUILD_STAGE/Sansan FilmLab.app"
mkdir -p "$B" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
python3 "$E/filmlab_compile.py" "$B"
swiftc -j 8 -module-cache-path "$B/ModuleCache" -swift-version 5 -O -target arm64-apple-macosx15.0 -import-objc-header "$ROOT/Source/Bridge.h" -I"$E/include" "$ROOT/Source/"*.swift "$B/libfilm.a" -lc++ -framework Metal -framework Foundation -framework QuartzCore -framework CoreText -framework CoreGraphics -framework Accelerate -framework AVFoundation -framework AppKit -framework SwiftUI -framework CoreImage -o "$APP/Contents/MacOS/SansanFilmLab"
cp -R "$ROOT/ColorResources" "$APP/Contents/Resources/"
python3 "$E/filmlab_resources.py" "$APP/Contents/Resources/engine"
cp -R "$ROOT/Vendor/license/" "$APP/Contents/Resources/Licenses/"
cp "$E/third_party/metal-cpp/LICENSE.txt" "$APP/Contents/Resources/Licenses/metal-cpp-Apache-2.0.txt"
cp "$ROOT/MODIFICATIONS.txt" "$APP/Contents/Resources/Licenses/FilmLab-MODIFICATIONS.txt"
cp "$ROOT/Examples/调色测试片_24fps.mp4" "$APP/Contents/Resources/Demo.mp4"
cp "$ROOT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
# Publish the complete signed bundle; never copy profile files into a running bundle.
if [[ -e "$DEST" ]]; then mv "$DEST" "$DEST.previous-$(date +%Y%m%d-%H%M%S)-$$"; fi
mv "$APP" "$DEST"
echo "Built: $DEST"
