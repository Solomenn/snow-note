#!/bin/bash
# 编译成 build/SnowNote.app，再打包成 build/SnowNote.zip
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build
APP=build/SnowNote.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -swift-version 5 -O -parse-as-library \
    -target "$arch-apple-macos14.0" \
    Sources/*.swift -o "build/SnowNote-$arch"
done
lipo -create build/SnowNote-arm64 build/SnowNote-x86_64 -output "$APP/Contents/MacOS/SnowNote"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # 图标
codesign --force --sign - "$APP"
(cd build && ditto -c -k --keepParent SnowNote.app SnowNote.zip)
echo "built $APP"
