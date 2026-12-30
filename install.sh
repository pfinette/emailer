#!/usr/bin/env bash

# Build Emailer.app and its menu bar helper Emailer Mini and install both to /Applications/Werkzeuge.
# Pass --build-only to stop after assembling both bundles, without installing.

set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building the app"
swift build -c release

# Assembled in a .noindex folder, so Spotlight and Alfred don't list a second copy.
APP=".build/bundle.noindex/Emailer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Emailer" "$APP/Contents/MacOS/Emailer"

ICONSET=".build/Emailer.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Emailer.icns"
cp assets/plane-ink.svg assets/plane-tint.svg "$APP/Contents/Resources/"
rm -rf "$ICONSET"

VERSION=2026.12.30.2
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Emailer</string>
  <key>CFBundleDisplayName</key><string>Emailer</string>
  <key>CFBundleIdentifier</key><string>local.emailer</string>
  <key>CFBundleExecutable</key><string>Emailer</string>
  <key>CFBundleIconFile</key><string>Emailer</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <!-- Files Emailer writes, mail attachments among them, get Gatekeeper's quarantine, as Mail's do. -->
  <key>LSFileQuarantineEnabled</key><true/>
  <key>NSContactsUsageDescription</key><string>Emailer suggests addresses from Contacts as you write mail.</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>local.emailer</string>
    <key>CFBundleURLSchemes</key><array><string>emailer</string></array>
  </dict><dict>
    <key>CFBundleURLName</key><string>Email address</string>
    <key>CFBundleTypeRole</key><string>Editor</string>
    <key>CFBundleURLSchemes</key><array><string>mailto</string></array>
  </dict></array>
</dict>
</plist>
PLIST

# Ad-hoc signature. The app is not notarized.
codesign --force --deep --sign - "$APP"
echo "==> Assembled $APP"
[[ "${1:-}" == "--build-only" ]] && { (cd mini && ./install.sh --build-only); exit 0; }

# Replace a running copy, then start the new one.
RUNNING=0
if pgrep -xq Emailer; then
  RUNNING=1
  osascript -e 'quit app "Emailer"'
  # A mail on its way out holds the quit for up to 30 seconds.
  for _ in {1..175}; do pgrep -xq Emailer || break; sleep 0.2; done
  if pgrep -xq Emailer; then echo "Emailer didn't quit. Quit it and rerun." >&2; exit 1; fi
fi

APPS_DIR="${APPS_DIR:-/Applications/Werkzeuge}"
mkdir -p "$APPS_DIR"
rm -rf "$APPS_DIR/Emailer.app"
cp -R "$APP" "$APPS_DIR/"
# Emailer Mini's dot opens emailer://inbox, so Launch Services must know the scheme now, not at the next scan.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APPS_DIR/Emailer.app"
echo "==> Installed $APPS_DIR/Emailer.app"
[[ $RUNNING == 1 ]] && open "$APPS_DIR/Emailer.app"

# Emailer Mini, the menu bar helper, ships with Emailer.
(cd mini && ./install.sh "$@")
