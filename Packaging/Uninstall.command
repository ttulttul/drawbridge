#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin
support="${HOME:?}/Library/Application Support"
root="$support/Drawbridge"
host="$support/Google/Chrome/NativeMessagingHosts/io.github.ttulttul.drawbridge.json"
binary="$root/Drawbridge.app/Contents/MacOS/Drawbridge"
if [[ -L "$root" || -L "$host" ]]; then echo "Unexpected symbolic link." >&2; exit 1; fi
if [[ -f "$host" && "$(plutil -extract path raw "$host")" == "$binary" ]]; then rm "$host"; fi
if [[ -f "$root/.drawbridge-install" ]]; then
    rm -rf "$root/Drawbridge.app" "$root/Extension"
    rm -f "$root/Uninstall.command" "$root/.drawbridge-install"
    rmdir "$root" 2>/dev/null || echo "Other files were left in $root"
fi
echo "Removed the native bridge. Remove Drawbridge in chrome://extensions as well."
