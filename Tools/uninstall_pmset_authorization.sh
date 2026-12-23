#!/bin/zsh
set -euo pipefail

RULE_FILE="/etc/sudoers.d/chatgpt_awake"
USER_NAME="$(/usr/bin/id -un)"
EXPECTED="${USER_NAME} ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"

if ! /usr/bin/sudo /usr/bin/test -e "$RULE_FILE"; then
  print "No ChatGPT Awake pmset rule is installed."
  exit 0
fi

CONTENT="$(/usr/bin/sudo /bin/cat "$RULE_FILE")"
if [[ "$CONTENT" != "$EXPECTED" ]]; then
  print -u2 "The sudoers file differs from the rule managed by this project; refusing to remove it."
  exit 1
fi

/usr/bin/sudo /bin/rm -f "$RULE_FILE"
/usr/bin/sudo /usr/sbin/visudo -c
print "Removed the ChatGPT Awake pmset rule."
