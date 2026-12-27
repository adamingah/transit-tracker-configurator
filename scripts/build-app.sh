#!/bin/bash
# Builds "dist/Transit Tracker.app", signed for use on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${VERSION:-2.0.0}"
app="dist/Transit Tracker.app"
swift build -c release --product Configurator
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Configurator" "$app/Contents/MacOS/Configurator"
strip -S -x "$app/Contents/MacOS/Configurator"   # leaves out build paths from this Mac
icons="$(mktemp -d)/AppIcon.iconset"
swift scripts/icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.adamingah.transit-tracker-configurator</string>
  <key>CFBundleName</key><string>Transit Tracker</string>
  <key>CFBundleExecutable</key><string>Configurator</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Finds your Transit Tracker on Wi-Fi and changes its settings.</string>
  <key>NSBonjourServices</key><array><string>_http._tcp</string></array>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
