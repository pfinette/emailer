#!/usr/bin/env bash

# Build Dart.app and its menu bar helper Dart Mini (universal: Apple Silicon and Intel) and install both to /Applications/Werkzeuge.
# Pass --build-only to stop after assembling both bundles, without installing.

set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building the app"
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"

# Assembled in a .noindex folder, so Spotlight and Alfred don't list a second copy.
APP=".build/bundle.noindex/Dart.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release "${ARCHS[@]}" --show-bin-path)/Dart" "$APP/Contents/MacOS/Dart"

ICONSET=".build/Dart.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Dart.icns"
cp assets/plane-ink.svg assets/plane-tint.svg "$APP/Contents/Resources/"
rm -rf "$ICONSET"

VERSION=0.1.0
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Dart</string>
  <key>CFBundleDisplayName</key><string>Dart</string>
  <key>CFBundleIdentifier</key><string>local.dart</string>
  <key>CFBundleExecutable</key><string>Dart</string>
  <key>CFBundleIconFile</key><string>Dart</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <!-- Files Dart writes, mail attachments among them, get Gatekeeper's quarantine, as Mail's do. -->
  <key>LSFileQuarantineEnabled</key><true/>
  <key>NSContactsUsageDescription</key><string>Dart suggests addresses from Contacts as you write mail.</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>local.dart</string>
    <key>CFBundleURLSchemes</key><array><string>dart</string></array>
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
if pgrep -xq Dart; then
  RUNNING=1
  osascript -e 'quit app "Dart"'
  for _ in {1..50}; do pgrep -xq Dart || break; sleep 0.2; done
  if pgrep -xq Dart; then echo "Dart didn't quit. Quit it and rerun." >&2; exit 1; fi
fi

APPS_DIR="${APPS_DIR:-/Applications/Werkzeuge}"
mkdir -p "$APPS_DIR"
rm -rf "$APPS_DIR/Dart.app"
cp -R "$APP" "$APPS_DIR/"
# Dart Mini's dot opens dart://inbox, so Launch Services must know the scheme now, not at the next scan.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APPS_DIR/Dart.app"
echo "==> Installed $APPS_DIR/Dart.app"
[[ $RUNNING == 1 ]] && open "$APPS_DIR/Dart.app"

# Dart Mini, the menu bar helper, ships with Dart.
(cd mini && ./install.sh "$@")
