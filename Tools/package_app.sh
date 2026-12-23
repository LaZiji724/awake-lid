#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"
swift build -c release

APP="$ROOT/dist/ChatGPT Awake.app"
mkdir -p "$ROOT/dist"
if [[ -e "$APP" ]]; then
  BACKUP="$ROOT/dist/ChatGPT Awake.previous.$(date +%Y%m%d-%H%M%S).app"
  mv "$APP" "$BACKUP"
  echo "Previous bundle moved to: $BACKUP"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/chatgpt-awake "$APP/Contents/MacOS/ChatGPT Awake"
cp .build/release/awake-recovery "$APP/Contents/Resources/awake-recovery"
cp Docs/Recovery.md "$APP/Contents/Resources/Recovery.md"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDisplayName</key><string>合盖防休眠</string>
<key>CFBundleName</key><string>合盖防休眠</string>
<key>CFBundleExecutable</key><string>ChatGPT Awake</string>
<key>CFBundleIdentifier</key><string>com.openai.chatgpt-awake</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP" >/dev/null
  echo "Applied ad-hoc development signature."
else
  echo "codesign is unavailable; bundle remains unsigned."
fi
echo "Created: $APP"
echo "This is a local development bundle; use Developer ID signing and notarization before distribution."
