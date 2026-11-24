#!/bin/bash
# Baut Kyklos für macOS: dist/Kyklos.app und dist/Kyklos-<Version>-mac.dmg.
#
# Voraussetzung: die Command Line Tools von Apple (einmalig: xcode-select --install). Xcode ist nicht nötig.
# Das Programm läuft auf Macs mit Apple-Chip und mit Intel-Prozessor ab macOS 13.
#
#   mac/build.sh
#
# Signatur: Liegt im Schlüsselbund ein Zertifikat „Kyklos Entwicklung“ (oder steht in KYKLOS_SIGN der Name eines
# anderen), wird damit signiert – dann behält macOS die Freigabe „Bedienungshilfen“ auch nach einem Neubau. Sonst
# wird ad hoc signiert, und die Freigabe muss nach jedem Update neu erteilt werden.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(dirname "$here")"
dist="$root/dist"
build="$here/.build"
version="$(sed -n 's/.*public const string Version = "\(.*\)";.*/\1/p' "$root/src/App.cs")"
[ -n "$version" ] || { echo "Version nicht gefunden (src/App.cs)"; exit 1; }
echo "Kyklos $version für macOS"

cd "$here"
for arch in arm64 x86_64; do
    swift build -c release --triple "$arch-apple-macosx13.0"
done

app="$dist/Kyklos.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create -output "$app/Contents/MacOS/Kyklos" \
    "$build/arm64-apple-macosx/release/Kyklos" "$build/x86_64-apple-macosx/release/Kyklos"

# Die Liniensymbole kommen aus der Windows-Version, damit es sie nur an einer Stelle gibt.
perl "$here/tools/extract-icons.pl" "$root/src/Icons.cs" > "$app/Contents/Resources/icons.json"

# Programmsymbol: das Programm zeichnet es selbst.
iconset="$build/Kyklos.iconset"
rm -rf "$iconset"; mkdir -p "$iconset"
"$app/Contents/MacOS/Kyklos" --dev-icon "$build/icon-1024.png"
for s in 16 32 128 256 512; do
    sips -z $s $s "$build/icon-1024.png" --out "$iconset/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d "$build/icon-1024.png" --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/Kyklos.icns"

build_no="$(git -C "$root" rev-list --count HEAD 2>/dev/null || echo 1)"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Kyklos</string>
    <key>CFBundleDisplayName</key><string>Kyklos</string>
    <key>CFBundleIdentifier</key><string>de.asklaion.kyklos</string>
    <key>CFBundleExecutable</key><string>Kyklos</string>
    <key>CFBundleIconFile</key><string>Kyklos</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$build_no</string>
    <key>CFBundleDevelopmentRegion</key><string>de</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Florian Rasche · MIT-Lizenz</string>
</dict>
</plist>
PLIST

identity="${KYKLOS_SIGN:-}"
# Ein selbst erstelltes Zertifikat „Kyklos Entwicklung“ im Schlüsselbund wird von selbst genommen.
if [ -z "$identity" ] && security find-identity -p codesigning 2>/dev/null | grep -q '"Kyklos Entwicklung"'; then
    identity="Kyklos Entwicklung"
fi
identity="${identity:--}"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Signiert: $( [ "$identity" = "-" ] && echo "ad hoc" || echo "$identity")"

# Disk-Image: Kyklos.app und eine Verknüpfung zum Programme-Ordner zum Hineinziehen.
dmg="$dist/Kyklos-$version-mac.dmg"
stage="$build/dmg"
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Programme"
hdiutil create -volname "Kyklos $version" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$dmg" >/dev/null
rm -rf "$stage"
echo "Fertig: $dmg"
