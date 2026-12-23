#!/bin/zsh
set -euo pipefail

PLIST="$HOME/Library/LaunchAgents/com.openai.chatgpt-awake.plist"

if launchctl print "gui/$UID/com.openai.chatgpt-awake" >/dev/null 2>&1; then
  launchctl bootout "gui/$UID/com.openai.chatgpt-awake" || true
fi
if [[ -e "$PLIST" ]]; then
  rm "$PLIST"
  print "Login launch disabled."
else
  print "Login launch is not installed."
fi
