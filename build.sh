#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/Wake up alarm.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>WakeUp</string>
  <key>CFBundleIdentifier</key><string>local.wake-up-alarm</string>
  <key>CFBundleName</key><string>Wake up alarm</string>
  <key>CFBundleDisplayName</key><string>Wake up alarm</string>
  <key>CFBundleIconFile</key><string>AppIcon.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
for number in {1..10}; do
  if [[ ! -s "$app/Contents/Resources/$number.wav" ]]; then
    say -r 210 --file-format=WAVE --data-format=LEI16@44100 --channels=1 -o "$app/Contents/Resources/$number.wav" "$number"
  fi
done
icon_dir=$(mktemp -d -t wake-up-icon)
trap 'rm -r "$icon_dir"' EXIT
iconset="$icon_dir/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp rooster.wav RadioStudio.jpg "$app/Contents/Resources/"
swiftc -target "$(uname -m)-apple-macos13.0" main.swift -o "$app/Contents/MacOS/WakeUp"
codesign --force --sign - "$app"
if [[ "${1:-}" == "--open" ]]; then open "$app"; fi
