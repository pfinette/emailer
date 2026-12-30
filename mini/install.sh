#!/usr/bin/env bash

# Build Emailer Mini.app and install it to /Applications/Werkzeuge.
# Pass --build-only to stop after assembling .build/bundle.noindex/Emailer Mini.app.

set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building the app"
swift build -c release

# Assembled in a .noindex folder, so Spotlight and Alfred don't list a second copy.
APP=".build/bundle.noindex/Emailer Mini.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/EmailerMini" "$APP/Contents/MacOS/EmailerMini"

ICONSET=".build/EmailerMini.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/EmailerMini.icns"
rm -rf "$ICONSET"
cp assets/plane.svg "$APP/Contents/Resources/plane.svg"

VERSION=2026.12.30.4
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Emailer Mini</string>
  <key>CFBundleDisplayName</key><string>Emailer Mini</string>
  <key>CFBundleIdentifier</key><string>local.emailermini</string>
  <key>CFBundleExecutable</key><string>EmailerMini</string>
  <key>CFBundleIconFile</key><string>EmailerMini</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature. The app is not notarized.
codesign --force --deep --sign - "$APP"
echo "==> Assembled $APP"
[[ "${1:-}" == "--build-only" ]] && exit 0

# Replace a running copy, then start the new one.
RUNNING=0
if pgrep -xq EmailerMini; then
  RUNNING=1
  osascript -e 'quit app "Emailer Mini"'
  for _ in {1..50}; do pgrep -xq EmailerMini || break; sleep 0.2; done
  if pgrep -xq EmailerMini; then echo "Emailer Mini didn't quit. Quit it and rerun." >&2; exit 1; fi
fi

APPS_DIR="${APPS_DIR:-/Applications/Werkzeuge}"
mkdir -p "$APPS_DIR"
rm -rf "$APPS_DIR/Emailer Mini.app"
cp -R "$APP" "$APPS_DIR/"
echo "==> Installed $APPS_DIR/Emailer Mini.app"
[[ $RUNNING == 1 ]] && open "$APPS_DIR/Emailer Mini.app"
true
