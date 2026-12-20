#!/bin/bash
# Builds AndroidMirror.app in this folder.
set -e
cd "$(dirname "$0")"
swift build -c release
APP="AndroidMirror.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/AndroidMirror "$APP/Contents/MacOS/AndroidMirror"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>Android Mirror</string>
<key>CFBundleExecutable</key><string>AndroidMirror</string>
<key>CFBundleIdentifier</key><string>local.androidmirror.app</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Android Mirror telefoningizdagi ilova bilan Wi-Fi orqali ulanadi.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"
