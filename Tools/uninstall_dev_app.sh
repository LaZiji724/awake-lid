#!/bin/zsh
set -euo pipefail

APP="$HOME/Applications/ChatGPT Awake.app"
PLIST="$HOME/Library/LaunchAgents/com.openai.chatgpt-awake.plist"

if launchctl print "gui/$UID/com.openai.chatgpt-awake" >/dev/null 2>&1; then
  print -u2 "Disable login launch first with Tools/uninstall_launch_agent.sh"
  exit 1
fi
if [[ -e "$PLIST" ]]; then
  print -u2 "Remove login launch first with Tools/uninstall_launch_agent.sh"
  exit 1
fi

if [[ ! -e "$APP" ]]; then
  print "Development app is not installed."
  exit 0
fi
mv "$APP" "/tmp/ChatGPT Awake.removed.$(date +%Y%m%d-%H%M%S).app"
print "Moved development app out of Applications."
