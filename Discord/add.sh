#!/bin/bash
# Adds the Discord Social SDK to an IPA, so that the tweak can show the song as a Discord activity.
# The SDK is not part of this repository: its download link is in the Discord Developer Portal.
# Usage: add.sh app.ipa https://.../DiscordSocialSdk.zip
set -euo pipefail

IPA="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
SOURCE="$(cd "$(dirname "$0")/../Source" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

# Links of Dropbox only lead to the file itself with dl=1
curl -fsSL --retry 3 -o sdk.zip "${2/dl=0/dl=1}" || { echo "::error::The Discord SDK could not be downloaded."; exit 1; }
unzip -q sdk.zip '*/lib/release/discord_partner_sdk.xcframework/ios-arm64/*' -d sdk || { echo "::error::The file is not the Discord Social SDK for C++."; exit 1; }
rm sdk.zip
FRAMEWORK="$(find sdk -type d -name discord_partner_sdk.framework | head -1)"

APP="$(unzip -Z1 "$IPA" | grep -oE '^Payload/[^/]+\.app/Info\.plist$' | head -1 | xargs dirname)"
unzip -q "$IPA" "$APP/Info.plist"
INFO="$APP/Info.plist"
mkdir -p "$APP/Frameworks"
cp -R "$FRAMEWORK" "$APP/Frameworks/"
rm -rf "$APP/Frameworks/discord_partner_sdk.framework/"{Headers,Modules}

# Discord comes back to the app with this scheme, and the SDK has to know whether its app is installed
ID="$(sed -nE 's/^static const uint64_t kApplicationID = ([0-9]+);.*/\1/p' "$SOURCE/YTMUDiscord.m")"
[ -n "$ID" ]
python3 -I - "$INFO" "$ID" <<'PYTHON'
import plistlib, sys
path, application = sys.argv[1:]
with open(path, "rb") as file:
    info = plistlib.load(file)
info.setdefault("CFBundleURLTypes", []).append({"CFBundleURLName": "discord", "CFBundleURLSchemes": ["discord-" + application]})
info.setdefault("LSApplicationQueriesSchemes", []).append("discord")
with open(path, "wb") as file:
    plistlib.dump(info, file, fmt=plistlib.FMT_BINARY)
PYTHON

zip -qr "$IPA" Payload
unzip -l "$IPA" | grep discord_partner_sdk
