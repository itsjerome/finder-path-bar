#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
root="$(pwd -P)"
output="$root/build"
bundle="$output/FinderPathBar.app"
mkdir -p "$output/ModuleCache"
staging="$(mktemp -d "$output/staging.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
candidate="$staging/FinderPathBar.app"
mkdir -p "$candidate/Contents/MacOS"

minimum_version="$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' Info.plist)"
case "${1:-}" in
    "") architectures=("$(uname -m)") ;;
    --universal) architectures=(arm64 x86_64) ;;
    *) echo "Usage: $0 [--universal]" >&2; exit 2 ;;
esac
parts=()
for arch in "${architectures[@]}"; do
    part="$staging/FinderPathBar-$arch"
    /usr/bin/xcrun swiftc -swift-version 5 -O \
        -module-cache-path "$output/ModuleCache" \
        -target "$arch-apple-macosx$minimum_version" \
        -module-name FinderPathBar Sources/*.swift -o "$part"
    parts+=("$part")
done
/usr/bin/lipo -create "${parts[@]}" -output "$candidate/Contents/MacOS/FinderPathBar"
/usr/bin/plutil -lint Info.plist FinderPathBar.entitlements Resources/*.lproj/*.strings
cp Info.plist "$candidate/Contents/Info.plist"
mkdir -p "$candidate/Contents/Resources"
cp -R Resources/*.lproj "$candidate/Contents/Resources/"
cp Resources/MenuBarTemplate.pdf "$candidate/Contents/Resources/"

iconset="$staging/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    /usr/bin/sips -z "$size" "$size" Resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    /usr/bin/sips -z "$retina" "$retina" Resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$iconset" -o "$candidate/Contents/Resources/AppIcon.icns"

# Set SIGN_IDENTITY to a trusted Apple Development or Developer ID certificate
# fingerprint to keep using the same certificate on subsequent local builds.
/usr/bin/codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none \
    --entitlements FinderPathBar.entitlements "$candidate"
/usr/bin/codesign --verify --strict --verbose=2 "$candidate"

# Only replace the previous build after compiling and verifying the new one.
if [[ -e "$bundle" ]]; then
    mv "$bundle" "$staging/previous.app"
fi
if ! mv "$candidate" "$bundle"; then
    if [[ -d "$staging/previous.app" ]]; then
        mv "$staging/previous.app" "$bundle"
    fi
    exit 1
fi
printf '%s\n' "$bundle"
