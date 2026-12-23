#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
APP="$HOME/Applications/ChatGPT Awake.app"
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST="$PLIST_DIR/com.openai.chatgpt-awake.plist"
EXECUTABLE="$APP/Contents/MacOS/ChatGPT Awake"

if [[ ! -x "$EXECUTABLE" ]]; then
  print -u2 "Install the app first with Tools/install_dev_app.sh"
  exit 1
fi

mkdir -p "$PLIST_DIR"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.openai.chatgpt-awake</string>
<key>ProgramArguments</key><array><string>$EXECUTABLE</string></array>
<key>RunAtLoad</key><true/>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST

if launchctl print "gui/$UID/com.openai.chatgpt-awake" >/dev/null 2>&1; then
  launchctl kickstart -k "gui/$UID/com.openai.chatgpt-awake"
else
  launchctl bootstrap "gui/$UID" "$PLIST"
fi
print "Login launch enabled: $PLIST"
