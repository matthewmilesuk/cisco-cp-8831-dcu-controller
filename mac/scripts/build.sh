#!/bin/zsh
# Builds Softkey.app, and a .dmg to share it with. No admin rights needed.
#   scripts/build.sh          the app and the .dmg
#   scripts/build.sh debug    a debug app only
set -e
cd "${0:h}/.."
version=0.6.0
kind=release; [[ $1 == debug ]] && kind=debug

swift build -c $kind --arch arm64 --product Softkey
swift build -c $kind --arch arm64 --product softkey-script
out=build; app=$out/Softkey.app
mkdir -p $app/Contents/MacOS $app/Contents/Helpers $app/Contents/Resources
built=$(swift build -c $kind --arch arm64 --show-bin-path)
cp $built/Softkey $app/Contents/MacOS/Softkey
cp $built/softkey-script $app/Contents/Helpers/softkey-script     # runs JavaScript plugins
ditto ../plugins/basics $app/Contents/Resources/Plugins
ditto ../plugins/optional $app/Contents/Resources/Extras

set=$out/Softkey.iconset
if [[ ! -f $app/Contents/Resources/Softkey.icns ]]; then
    mkdir -p $set
    swift scripts/icon.swift $out/icon.png
    for size in 16 32 128 256 512; do
        sips -z $size $size $out/icon.png --out $set/icon_${size}x$size.png >/dev/null
        sips -z $((size * 2)) $((size * 2)) $out/icon.png --out $set/icon_${size}x$size@2x.png >/dev/null
    done
    iconutil -c icns $set -o $app/Contents/Resources/Softkey.icns
fi

cat > $app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>io.github.matthewmilesuk.softkey</string>
    <key>CFBundleName</key><string>Softkey</string>
    <key>CFBundleExecutable</key><string>Softkey</string>
    <key>CFBundleIconFile</key><string>Softkey</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSLocalNetworkUsageDescription</key><string>Plugins you turn on, such as Servers or Home Assistant, can reach devices on your network.</string>
    <key>NSCalendarsFullAccessUsageDescription</key><string>So the dial pad can show what’s next and how long until it starts. Softkey only reads your calendars, and nothing leaves this Mac.</string>
    <key>NSAppleEventsUsageDescription</key><string>Now Playing shows the track in Music or Spotify, and lets the keys control it.</string>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Signed for this Mac only. Sharing it without a warning would need an Apple developer account.
codesign --force --sign - $app/Contents/Helpers/softkey-script
codesign --force --sign - $app
echo "Built $app"

if [[ $kind == release ]]; then
    stage=$out/dmg
    mkdir -p $stage
    ditto $app $stage/Softkey.app
    [[ -e $stage/Applications ]] || ln -s /Applications $stage/Applications
    hdiutil create -quiet -ov -volname Softkey -srcfolder $stage -format UDZO $out/Softkey-$version.dmg
    echo "Built $out/Softkey-$version.dmg"
fi
