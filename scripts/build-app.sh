#!/bin/sh
# Builds "build/Focus Stacker.app" with an ad hoc signature.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product FocusStackerApp
bin="$(swift build -c release --show-bin-path)"

app="build/Focus Stacker.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/FocusStackerApp" "$app/Contents/MacOS/FocusStacker"
# The app's own texts are in the code; these make macOS use the same language.
cp -R Resources/en.lproj Resources/es.lproj "$app/Contents/Resources/"
rm -rf build/AppIcon.iconset
swift scripts/make-icon.swift Resources/Logo.svg build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>es</string></array>
    <key>CFBundleExecutable</key><string>FocusStacker</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>rebel.gloomy.FocusStacker</string>
    <key>CFBundleName</key><string>Focus Stacker</string>
    <key>CFBundleDisplayName</key><string>Focus Stacker</string>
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
