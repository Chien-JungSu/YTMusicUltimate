#!/bin/bash
# Lets the app in an IPA search for Cast devices with Bonjour: iOS only looks for services that
# Info.plist names. The app doesn't need this while it has the multicast entitlement, but it loses
# that when it is signed again (Source/Casting.x). Needs macOS.
# Usage: allow.sh app.ipa
set -euo pipefail

IPA="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

INFO="$(unzip -Z1 "$IPA" | grep -oE '^Payload/[^/]+\.app/Info\.plist$' | head -1)"
cd "$WORK"
unzip -q "$IPA" "$INFO"

/usr/libexec/PlistBuddy -c "Add :NSBonjourServices array" "$INFO" 2>/dev/null || true
# All devices, and those that support the receivers of YouTube Music and YouTube
for SERVICE in _googlecast._tcp _2DB7CC49._googlecast._tcp _233637DE._googlecast._tcp; do
    if ! /usr/libexec/PlistBuddy -c "Print :NSBonjourServices" "$INFO" | grep -qxF "    $SERVICE"; then
        /usr/libexec/PlistBuddy -c "Add :NSBonjourServices: string $SERVICE" "$INFO"
    fi
done
/usr/libexec/PlistBuddy -c "Print :NSBonjourServices" "$INFO"
plutil -lint "$INFO"

zip -q "$IPA" "$INFO"
