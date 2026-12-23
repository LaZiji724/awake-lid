#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"
APP_SOURCE="$ROOT/dist/ChatGPT Awake.app"
APP_DEST="$HOME/Applications/ChatGPT Awake.app"
REPLACE=false

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--replace" ) ]]; then
  print -u2 "Usage: Tools/install_dev_app.sh [--replace]"
  exit 2
fi
if [[ $# -eq 1 ]]; then
  REPLACE=true
fi

if [[ ! -x "$APP_SOURCE/Contents/MacOS/ChatGPT Awake" ]]; then
  print -u2 "Build the app first with Tools/package_app.sh"
  exit 1
fi
mkdir -p "$HOME/Applications"
if [[ -e "$APP_DEST" ]]; then
  if [[ "$REPLACE" != true ]]; then
    print -u2 "Refusing to overwrite existing app: $APP_DEST"
    print -u2 "Use --replace for an explicit development build upgrade."
    exit 1
  fi
  BACKUP="/tmp/ChatGPT Awake.previous.$(date +%Y%m%d-%H%M%S).app"
  mv "$APP_DEST" "$BACKUP"
  print "Previous app moved to: $BACKUP"
fi
ditto "$APP_SOURCE" "$APP_DEST"
print "Installed local development app at: $APP_DEST"
print "Launch with: open '$APP_DEST'"
