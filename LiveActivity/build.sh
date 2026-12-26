#!/bin/bash
# Adds the Live Activities for playlist downloads and lyrics to an IPA: an extension that draws them, and
# a library that lets the tweak start and update them. Needs Xcode.
# Usage: build.sh app.ipa [bundle ID that the app will get]
set -euo pipefail

IPA="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
SOURCE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

APP="$(unzip -Z1 "$IPA" | grep -oE '^Payload/[^/]+\.app/Info\.plist$' | head -1 | xargs dirname)"
cd "$WORK"
unzip -q "$IPA" "$APP/Info.plist"
INFO="$APP/Info.plist"
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$INFO"; }

NAME=YTMULiveActivity
EXTENSION="$APP/PlugIns/$NAME.appex"
mkdir -p "$EXTENSION" "$APP/Frameworks"
FLAGS=(-sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios17.0 -swift-version 5 -O -parse-as-library)

xcrun --sdk iphoneos swiftc "${FLAGS[@]}" -module-name "$NAME" -emit-library \
    -Xlinker -install_name -Xlinker "@rpath/$NAME.dylib" \
    "$SOURCE/Attributes.swift" "$SOURCE/Bridge.swift" -o "$APP/Frameworks/$NAME.dylib"

xcrun --sdk iphoneos swiftc "${FLAGS[@]}" -module-name "${NAME}Extension" -emit-executable -application-extension \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$SOURCE/Attributes.swift" "$SOURCE/Widget.swift" -o "$EXTENSION/$NAME"

cat > "$EXTENSION/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>YTMusicUltimate</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>$(value CFBundleIdentifier).$NAME</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>$(value CFBundleShortVersionString)</string>
    <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
    <key>CFBundleVersion</key><string>$(value CFBundleVersion)</string>
    <key>DTPlatformName</key><string>iphoneos</string>
    <key>MinimumOSVersion</key><string>17.0</string>
    <key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
    <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
</dict>
</plist>
PLIST
plutil -lint "$EXTENSION/Info.plist"
plutil -replace NSSupportsLiveActivities -bool true "$INFO"

# For the task that shows the progress since iOS 26. The second one is for tools that append
# something to the bundle ID when they sign the app.
/usr/libexec/PlistBuddy -c "Add :BGTaskSchedulerPermittedIdentifiers array" "$INFO" 2>/dev/null || true
for ID in $(printf '%s\n' "$(value CFBundleIdentifier)" "${2:-}" | sort -u); do
    /usr/libexec/PlistBuddy -c "Add :BGTaskSchedulerPermittedIdentifiers: string $ID.ytmu.*" "$INFO"
    /usr/libexec/PlistBuddy -c "Add :BGTaskSchedulerPermittedIdentifiers: string $ID.*" "$INFO"
done
/usr/libexec/PlistBuddy -c "Print :BGTaskSchedulerPermittedIdentifiers" "$INFO"

zip -qr "$IPA" Payload
unzip -l "$IPA" | grep "$NAME"
