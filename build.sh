#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build=build
app="$build/MacLink.app"
identity="${MACLINK_SIGN_IDENTITY:--}"
profile="${MACLINK_NOTARY_PROFILE:-}"
if [[ -n "$profile" && "$identity" != "Developer ID Application"* ]]; then
    echo "Notarization requires a Developer ID Application identity." >&2
    exit 1
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$build/MacLink.iconset"
xcrun swift Tools/Icon.swift "$build/MacLink.iconset"
iconutil -c icns "$build/MacLink.iconset" -o "$app/Contents/Resources/MacLink.icns"
for arch in arm64 x86_64; do
    xcrun swiftc -O -swift-version 5 -target "${arch}-apple-macos12.0" Sources/*.swift -o "$build/MacLink-$arch"
done
xcrun lipo -create "$build/MacLink-arm64" "$build/MacLink-x86_64" -output "$app/Contents/MacOS/MacLink"
cp Info.plist "$app/Contents/"
codesign --force --options runtime --sign "$identity" "$app"
codesign --verify --strict "$app"
if [[ -n "$profile" ]]; then
    ditto -c -k --keepParent "$app" "$build/MacLink-submission.zip"
    xcrun notarytool submit "$build/MacLink-submission.zip" --keychain-profile "$profile" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
fi
ditto -c -k --keepParent "$app" "$build/MacLink.zip"
