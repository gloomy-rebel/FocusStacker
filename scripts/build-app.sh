#!/bin/sh
# Builds build/FocusStacker.app with an ad hoc signature.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product FocusStackerApp
bin="$(swift build -c release --show-bin-path)"

app="build/FocusStacker.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/FocusStackerApp" "$app/Contents/MacOS/FocusStacker"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>es</string>
    <key>CFBundleExecutable</key><string>FocusStacker</string>
    <key>CFBundleIdentifier</key><string>rebel.gloomy.FocusStacker</string>
    <key>CFBundleName</key><string>FocusStacker</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$app"
echo "Creada $app"
