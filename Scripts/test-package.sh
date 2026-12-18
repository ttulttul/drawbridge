#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drawbridge-install.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
(cd dist && shasum -a 256 -c Drawbridge.zip.sha256)
ditto -x -k dist/Drawbridge.zip "$tmp"
export HOME="$tmp/A test home"
bundle="$tmp/Drawbridge"
root="$HOME/Library/Application Support/Drawbridge"
host="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts/io.github.ttulttul.drawbridge.json"
app="$root/Drawbridge.app"
bin="$app/Contents/MacOS/Drawbridge"
install_bridge() { "$bundle/Install.command" > /dev/null; }
install_bridge
touch "$root/keep-me"
install_bridge
[[ -f "$root/keep-me" ]]
codesign --verify --strict "$app"
codesign -dv --verbose=4 "$app" 2>&1 | grep -E 'flags=.*runtime'
[[ "$(plutil -extract path raw "$host")" == "$bin" ]]
[[ "$(plutil -extract type raw "$host")" == stdio ]]
[[ "$(plutil -extract allowed_origins raw "$host")" == 1 ]]
origin="$(plutil -extract allowed_origins.0 raw "$host")"
[[ "$origin" == chrome-extension://bhiijimlglfgfnpfmmdfillcfchomkjc/ ]]
diff -r Extension "$root/Extension"
version="$(plutil -extract version raw -expect string "$root/Extension/manifest.json")"
for key in CFBundleShortVersionString CFBundleVersion; do
    [[ "$(plutil -extract "$key" raw -expect string "$app/Contents/Info.plist")" == "$version" ]]
done
echo "PASS matching app and extension versions ($version)"
[[ -x "$bin" && -x "$root/Uninstall.command" ]]
if "$bin" "$origin" </dev/null >"$tmp/output" 2>"$tmp/errors"; then
    echo "Host accepted a non-Chrome parent." >&2
    exit 1
fi
[[ ! -s "$tmp/output" && ! -s "$tmp/errors" ]]
"$root/Uninstall.command"
[[ -f "$root/keep-me" && ! -e "$app" && ! -e "$root/Extension" ]]
rm "$root/keep-me"
rmdir "$root"
[[ ! -e "$host" && ! -e "$root" ]]
echo '{"path":"/unrelated"}' > "$host"
if install_bridge 2>/dev/null; then echo "Replaced an unrelated manifest." >&2; exit 1; fi
[[ "$(plutil -extract path raw "$host")" == /unrelated ]]
rm "$host"
echo 'tamper' >> "$bundle/Drawbridge.app/Contents/Resources/Extension/background.js"
if install_bridge 2>/dev/null; then echo "Accepted a modified extension." >&2; exit 1; fi
[[ ! -e "$host" && ! -e "$root" ]]
echo "PASS package integrity, user-scoped install, update, caller rejection and uninstall"
