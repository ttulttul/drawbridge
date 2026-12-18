#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin
umask 077
cd "$(dirname "$0")"
source_app="$PWD/Drawbridge.app"
support="${HOME:?}/Library/Application Support"
root="$support/Drawbridge"
hosts="$support/Google/Chrome/NativeMessagingHosts"
host="$hosts/io.github.ttulttul.drawbridge.json"
binary="$root/Drawbridge.app/Contents/MacOS/Drawbridge"

refuse() { echo "Cannot replace an unrelated file at $1" >&2; exit 1; }
codesign --verify --strict --verbose=2 "$source_app"
[[ "$(plutil -extract CFBundleIdentifier raw "$source_app/Contents/Info.plist")" == io.github.ttulttul.drawbridge ]]
[[ ! -L "$root" && ! -L "$host" && ! -L "$hosts" ]] || refuse "$root or $host"
if [[ -e "$root" && ! -f "$root/.drawbridge-install" ]]; then refuse "$root"; fi
if [[ -e "$host" && "$(plutil -extract path raw "$host")" != "$binary" ]]; then refuse "$host"; fi

mkdir -p "$hosts" "$root"
staging=$(mktemp -d "$support/.drawbridge.XXXXXXXX")
managed=("Drawbridge.app" "Extension" "Uninstall.command" ".drawbridge-install")
committed=no
cleanup() {
    if [[ "$committed" != yes && -d "$staging/old" ]]; then
        for file in "${managed[@]}"; do
            if [[ ! -e "$staging/new/$file" ]]; then rm -rf "$root/$file"; fi
            if [[ -e "$staging/old/$file" ]]; then mv "$staging/old/$file" "$root/"; fi
        done
    fi
    rm -rf "$staging"
    rmdir "$root" 2>/dev/null || true
}
trap cleanup EXIT
mkdir "$staging/new"
ditto "$source_app" "$staging/new/Drawbridge.app"
app="$staging/new/Drawbridge.app"
codesign --verify --strict "$app"
ditto "$app/Contents/Resources/Extension" "$staging/new/Extension"
cp "$app/Contents/Resources/NativeHost.json" "$staging/host.json"
plutil -insert path -string "$binary" "$staging/host.json"
plutil -convert json "$staging/host.json"
cp Uninstall.command "$staging/new/"
touch "$staging/new/.drawbridge-install"

mkdir "$staging/old"
for file in "${managed[@]}"; do
    [[ ! -L "$root/$file" ]] || refuse "$root/$file"
    if [[ -e "$root/$file" ]]; then mv "$root/$file" "$staging/old/"; fi
    mv "$staging/new/$file" "$root/"
done
mv -f "$staging/host.json" "$host"
committed=yes
printf '\nInstalled Drawbridge for this user.\n'
printf 'In Chrome, open chrome://extensions, enable Developer mode and choose Load unpacked.\n'
printf 'Press Command-Shift-G in the folder chooser and enter\n\n%s\n\n' "$root/Extension"
printf 'For an update, reload the existing extension. Use Command-Shift-L on an HTTPS login form.\n'
