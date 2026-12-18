#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
identity=${SIGN_IDENTITY:--}
account=${OP_ACCOUNT_ID:-}
if [[ -n "$account" && ! "$account" =~ ^[a-z0-9]{26}$ ]]; then
    echo "OP_ACCOUNT_ID must be a 26-character 1Password account ID." >&2
    exit 1
fi

swift build -c release --product Drawbridge
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
folder="$stage/Drawbridge"
app="$folder/Drawbridge.app"
resources="$app/Contents/Resources"
icons="$stage/Drawbridge.iconset"
mkdir -p "$resources/Extension" "$app/Contents/MacOS" "$icons"
install -m 755 "$bin/Drawbridge" "$app/Contents/MacOS/"
cp Packaging/Info.plist "$app/Contents/"
cp Extension/{icon-{16,32,48,128}.png,manifest.json,background.js} "$resources/Extension/"
version="$(plutil -extract version raw -expect string "$resources/Extension/manifest.json")"
plutil -insert CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -insert CFBundleVersion -string "$version" "$app/Contents/Info.plist"
if [[ -n "$account" ]]; then
    plutil -insert OPAccountID -string "$account" "$app/Contents/Info.plist"
fi
cp Packaging/NativeHost.json "$resources/"

swift run PickerPreview --icons "$stage/icons"
for size in 16 32 128 256 512; do
    cp "$stage/icons/icon-$size.png" "$icons/icon_${size}x${size}.png"
    cp "$stage/icons/icon-$((size*2)).png" "$icons/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$icons" -o "$resources/Drawbridge.icns"
timestamp=--timestamp
if [[ "$identity" == "-" ]]; then timestamp=--timestamp=none; fi
codesign --force --options runtime "$timestamp" --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"

cp Packaging/*.command Packaging/"Start Here.txt" LICENSE SECURITY.md "$folder/"
ditto -c -k --norsrc --keepParent "$folder" "$stage/Drawbridge.zip"
rm -rf "dist/Drawbridge"
mv "$folder" dist/
mv -f "$stage/Drawbridge.zip" dist/
(cd dist && shasum -a 256 Drawbridge.zip > Drawbridge.zip.sha256)
echo "Built Drawbridge $version at $PWD/dist/Drawbridge.zip"
