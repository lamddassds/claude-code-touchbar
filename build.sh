#!/bin/sh
# Builds build/Touchbar Claude.app
# Optional: TOUCHBAR_CLAUDE_APP_NAME (the app's name), TOUCHBAR_CLAUDE_ICON (a .icns file) and
# TOUCHBAR_CLAUDE_SIGN_IDENTITY (see the end).
set -e
cd "$(dirname "$0")"
NAME="${TOUCHBAR_CLAUDE_APP_NAME:-Touchbar Claude}"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ICONKEY=""
if [ -n "$TOUCHBAR_CLAUDE_ICON" ] && [ -f "$TOUCHBAR_CLAUDE_ICON" ]; then
  cp "$TOUCHBAR_CLAUDE_ICON" "$APP/Contents/Resources/AppIcon.icns"
  ICONKEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi
swiftc -O -o "$APP/Contents/MacOS/TouchbarClaude" Sources/*.swift -framework Cocoa
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  $ICONKEY
  <key>CFBundleIdentifier</key><string>com.touchbarclaude.app</string>
  <key>CFBundleExecutable</key><string>TouchbarClaude</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Lets the Touch Bar play, pause and skip songs in Spotify or Music.</string>
  <key>LSMinimumSystemVersion</key><string>10.15</string>
</dict></plist>
PLIST
# Optional: TOUCHBAR_CLAUDE_SIGN_IDENTITY (a code signing identity, name or SHA-1). Signed with one, macOS keeps
# the Accessibility permission across updates; signed ad hoc (the default), every new build needs the switch again.
if [ -n "$TOUCHBAR_CLAUDE_SIGN_IDENTITY" ] && codesign --force --sign "$TOUCHBAR_CLAUDE_SIGN_IDENTITY" "$APP" >/dev/null 2>&1; then
  echo "Signed with your identity (Accessibility stays allowed across updates)"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP"
