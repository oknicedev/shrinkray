#!/usr/bin/env bash
# Builds a distributable dist/ShrinkTank-<version>.dmg (plus an unversioned dist/ShrinkTank.dmg):
#   universal (Apple silicon + Intel) app with icon, signed, inside a DMG
#   whose window shows the app, an arrow, and the Applications folder.
#
# Signing:
#   Ad-hoc by default. This script never picks a certificate from the keychain by
#   itself: certificates there may belong to someone else's team (e.g. an employer).
#   SIGN_IDENTITY   set it (or put it in scripts/signing.local) to sign with a
#                   certificate you own: a self-signed one keeps macOS permissions
#                   across updates; a Developer ID one also allows notarization. Ideally a
#                   "Developer ID Application" one. The script shows the team and
#                   organisation and asks before signing.
#   Without Developer ID + notarization, people open the first install via
#   System Settings → Privacy & Security → "Open Anyway".
#   NOTARY_PROFILE  name of a notarytool keychain profile. Create it once with
#                   `xcrun notarytool store-credentials <name>` (it prompts for the
#                   app-specific password, which then lives in your Keychain).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)"
WORK="build/release"
APP="$WORK/ShrinkTank.app"
DMG="dist/ShrinkTank-$VERSION.dmg"
rm -rf "$WORK" && mkdir -p "$WORK" dist

echo "▸ Drawing artwork"
swift scripts/assets/draw.swift icon "$WORK/icon-1024.png"
swift scripts/assets/draw.swift dmg "$WORK/bg.png" 1
swift scripts/assets/draw.swift dmg "$WORK/bg@2x.png" 2
ICONSET="$WORK/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$WORK/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$WORK/AppIcon.icns"
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/background.tiff" >/dev/null 2>&1

echo "▸ Building universal binary"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/ShrinkTank"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ShrinkTank"
cp Support/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp "$WORK/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "▸ Signing"
# Your explicit signing choice, kept out of git (see scripts/signing.local.example).
[[ -z "${SIGN_IDENTITY:-}" && -f scripts/signing.local ]] && source scripts/signing.local
IDENTITY="${SIGN_IDENTITY:-}"
# Apple's timestamp service only accepts Apple-issued (Developer ID) certificates.
TIMESTAMP="--timestamp=none"; [[ "$IDENTITY" == "Developer ID"* ]] && TIMESTAMP="--timestamp"
if [[ -n "$IDENTITY" ]]; then
  scripts/confirm-identity.sh "$IDENTITY" || exit 1
  codesign --force --options runtime "$TIMESTAMP" --sign "$IDENTITY" "$APP"
  echo "  signed with $(echo "$IDENTITY" | sed -E 's/:.*//')"
else
  codesign --force --options runtime --sign - "$APP"
  echo "  ad-hoc signed (set SIGN_IDENTITY to use a certificate you own)"
fi

echo "▸ Packaging the in-app update (zip + checksum)"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/notarize.zip"
  xcrun notarytool submit "$WORK/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
fi
rm -f dist/ShrinkTank.app.zip dist/ShrinkTank.app.zip.sha256
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/ShrinkTank.app.zip
(cd dist && shasum -a 256 ShrinkTank.app.zip > ShrinkTank.app.zip.sha256)
# Copies from before the rename (ShrinkRay ≤ 1.4.1) update from ShrinkRay.app.zip and
# expect a ShrinkRay.app inside. Same signed bundle, only the folder name differs.
rm -rf "$WORK/legacy" dist/ShrinkRay.app.zip dist/ShrinkRay.app.zip.sha256
mkdir -p "$WORK/legacy" && cp -R "$APP" "$WORK/legacy/ShrinkRay.app"
ditto -c -k --sequesterRsrc --keepParent "$WORK/legacy/ShrinkRay.app" dist/ShrinkRay.app.zip
(cd dist && shasum -a 256 ShrinkRay.app.zip > ShrinkRay.app.zip.sha256)

echo "▸ Laying out DMG"
STAGE="$WORK/dmg"; mkdir -p "$STAGE/.background"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "$WORK/background.tiff" "$STAGE/.background/background.tiff"
README_NAME="Blocked by macOS? Read me.txt"
cat > "$STAGE/$README_NAME" <<'TXT'
ShrinkTank was blocked by macOS?

That's because this build isn't notarized by Apple. There are two ways to open it.


1. THE QUICK WAY: one Terminal command

   Open Terminal (Applications → Utilities → Terminal), paste this and press Return:

   curl -fsSL https://shrinktank.oknice.dev/install.sh | bash

   It downloads ShrinkTank from GitHub, checks its checksum, installs it in
   Applications and opens it. No password needed. Read the script first:
   https://shrinktank.oknice.dev/install.sh


2. THE SYSTEM SETTINGS WAY

   - In the "ShrinkTank.app" Not Opened dialog, click Done (not Move to Trash).
   - Open System Settings → Privacy & Security.
   - Scroll down to Security and click Open Anyway.
   - Confirm with your password, then click Open.


You only need to do this once. Later versions install from inside the app.
https://shrinktank.oknice.dev
TXT

# Build the writable image in a neutral temp folder: Finder's background-image
# alias records where the image file lives, and that ends up inside the DMG.
TMPDIR_DMG="$(mktemp -d /private/tmp/ShrinkTankDMG.XXXXXX)"
RW="$TMPDIR_DMG/rw.dmg"
# Finder addresses the disk by name, so eject any ShrinkTank volume already mounted
# (e.g. a previous DMG you opened to look at).
for v in /Volumes/ShrinkTank*; do [[ -d "$v" ]] && hdiutil detach -quiet -force "$v" || true; done
hdiutil create -quiet -volname "ShrinkTank" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size 80m "$RW"
MOUNT="$(hdiutil attach -readwrite -noverify -noautoopen -nobrowse "$RW" | awk -F'\t' '/\/Volumes\// {print $NF}')"
trap 'hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; rm -rf "$TMPDIR_DMG"' EXIT

# Volume icon = app icon. Hide every dot-file, even for people who show hidden files.
cp "$WORK/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
SetFile -a C "$MOUNT" 2>/dev/null || true
rm -rf "$MOUNT/.fseventsd"
chflags hidden "$MOUNT/.background" "$MOUNT/.VolumeIcon.icns"

# Finder writes the window layout into the volume's .DS_Store. Two passes,
# because Finder ignores some settings on a window it has only just opened.
# Hidden items are parked far below the visible area in case hidden files are shown.
for pass in 1 2; do
osascript <<OSA
tell application "Finder"
  tell disk "ShrinkTank"
    open
    delay 1
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    try
      set pathbar visible of container window to false
    end try
    set the bounds of container window to {200, 120, 860, 620}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 100
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "ShrinkTank.app" of container window to {170, 180}
    set position of item "Applications" of container window to {490, 180}
    set position of item "$README_NAME" of container window to {330, 390}
    repeat with hiddenName in {".background", ".VolumeIcon.icns", ".DS_Store", ".fseventsd", ".Trashes"}
      try
        set position of item (hiddenName as text) of container window to {170, 900}
      end try
    end repeat
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
done
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"

# The alias also stores this Mac's startup-disk name; blank it out so the DMG
# carries nothing about the machine that built it.
python3 - "$MOUNT/.DS_Store" "$(diskutil info / | awk -F': *' '/Volume Name/ {print $2; exit}')" <<'PY'
import plistlib, sys
path, host_volume = sys.argv[1], sys.argv[2]
data = open(path, 'rb').read()
if host_volume:
    for enc in (host_volume.encode('utf-8'), host_volume.encode('utf-16-be')):
        data = data.replace(enc, b'X' * len(enc) if len(enc) == len(host_volume) else ('X' * len(host_volume)).encode('utf-16-be'))
open(path, 'wb').write(data)
# Sanity checks: window size and nothing personal left behind.
i = data.find(b'bwspblob'); n = int.from_bytes(data[i+8:i+12], 'big')
bounds = plistlib.loads(data[i+12:i+12+n])['WindowBounds']
assert bounds.endswith('{660, 500}}'), f'Finder saved window bounds {bounds}, expected 660x500'
import os
for secret in {os.environ.get('USER', ''), os.path.expanduser('~')} - {''}:
    assert secret.encode() not in data and secret.encode('utf-16-be') not in data, 'local path leaked into .DS_Store'
print(f'  layout ok: {bounds}')
PY

chflags hidden "$MOUNT/.DS_Store" 2>/dev/null || true
chmod -Rf go-w "$MOUNT" || true
sync
hdiutil detach -quiet "$MOUNT"

rm -f "$DMG"
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -rf "$TMPDIR_DMG"; trap - EXIT
# Only sign the DMG with Developer ID (for notarization). A DMG signed with any other
# certificate, e.g. self-signed, is refused by macOS when downloaded, before it can
# even be opened; an unsigned DMG opens normally. The app inside stays signed either way.
if [[ "$IDENTITY" == "Developer ID"* ]]; then codesign --force "$TIMESTAMP" --sign "$IDENTITY" "$DMG"; fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "▸ Notarizing (a few minutes)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

# Unversioned copy, so .../releases/latest/download/ShrinkTank.dmg always
# points at the newest release.
cp "$DMG" dist/ShrinkTank.dmg

echo "✓ $DMG ($(du -h "$DMG" | cut -f1)) + dist/ShrinkTank.dmg + dist/ShrinkTank.app.zip (in-app update)"
