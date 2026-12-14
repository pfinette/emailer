#!/usr/bin/env bash

# Build Telex.app (universal: Apple Silicon and Intel) and install it to /Applications/Werkzeuge.
# Pass --build-only to stop after assembling .build/bundle.noindex/Telex.app.

set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building the app"
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"

# Assembled in a .noindex folder, so Spotlight and Alfred don't list a second copy.
APP=".build/bundle.noindex/Telex.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release "${ARCHS[@]}" --show-bin-path)/Telex" "$APP/Contents/MacOS/Telex"

ICONSET=".build/Telex.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Telex.icns"
rm -rf "$ICONSET"

VERSION=0.1.0
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Telex</string>
  <key>CFBundleDisplayName</key><string>Telex</string>
  <key>CFBundleIdentifier</key><string>local.telex</string>
  <key>CFBundleExecutable</key><string>Telex</string>
  <key>CFBundleIconFile</key><string>Telex</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSContactsUsageDescription</key><string>Telex suggests addresses from Contacts as you write mail.</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>local.telex</string>
    <key>CFBundleURLSchemes</key><array><string>telex</string></array>
  </dict></array>
</dict>
</plist>
PLIST

# Ad-hoc signature. The app is not notarized.
codesign --force --deep --sign - "$APP"
echo "==> Assembled $APP"
[[ "${1:-}" == "--build-only" ]] && exit 0

# Replace a running copy, then start the new one.
RUNNING=0
if pgrep -xq Telex; then
  RUNNING=1
  osascript -e 'quit app "Telex"'
  for _ in {1..50}; do pgrep -xq Telex || break; sleep 0.2; done
  if pgrep -xq Telex; then echo "Telex didn't quit. Quit it and rerun." >&2; exit 1; fi
fi

APPS_DIR="${APPS_DIR:-/Applications/Werkzeuge}"
mkdir -p "$APPS_DIR"
rm -rf "$APPS_DIR/Telex.app"
cp -R "$APP" "$APPS_DIR/"
# Post's dot opens telex://inbox, so Launch Services must know the scheme now, not at the next scan.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APPS_DIR/Telex.app"
echo "==> Installed $APPS_DIR/Telex.app"
[[ $RUNNING == 1 ]] && open "$APPS_DIR/Telex.app"
true
