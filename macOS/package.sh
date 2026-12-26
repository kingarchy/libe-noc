#!/bin/bash
# Build the unsigned-for-distribution macOS preview with the local Xcode toolchain.
set -euo pipefail

cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
product=LibeNocMac
bundle="LIBE NOC.app"
archive=LIBE-NOC-macOS-universal.zip
mkdir -p .build dist
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

app="$stage/$bundle"
contents="$app/Contents"
binary="$contents/MacOS/$product"
resources="$contents/Resources"
mkdir -p "$resources" "$contents/MacOS" "$stage/AppIcon.iconset"

for arch in arm64 x86_64; do
    swift build -c release --arch "$arch" --product "$product"
    bin="$(swift build -c release --arch "$arch" --show-bin-path)"
    cp "$bin/$product" "$stage/$arch"
done
xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$binary"
chmod 755 "$binary"
xcrun lipo "$binary" -verify_arch arm64 x86_64

cp packaging/Info.plist "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
cp ../dashboard.html "$resources/dashboard.html"
cp ../LICENSE "$resources/LICENSE"
swift packaging/icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$resources/AppIcon.icns"

# This ad-hoc signature is local only. It carries no Developer ID or notarization.
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$stage/$archive"
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")

# Always distribute the clean bundle rather than merging in older build contents.
if [[ -e "dist/$bundle" ]]; then
    mv "dist/$bundle" "$stage/previous.app"
fi
mv "$app" "$stage/$archive" "$stage/$archive.sha256" dist/
(cd dist && shasum -a 256 -c "$archive.sha256")
echo "LIBE NOC macOS preview: dist/$archive"
