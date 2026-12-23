#!/bin/zsh
set -euo pipefail

RULE_FILE="/etc/sudoers.d/chatgpt_awake"
USER_NAME="${SUDO_USER:-$(/usr/bin/stat -f%Su /dev/console)}"
if [[ -z "$USER_NAME" || "$USER_NAME" == "root" ]]; then
  print -u2 "Could not determine the logged-in console user; refusing to install a root-only rule."
  exit 1
fi
RULE="${USER_NAME} ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
TEMP_RULE="$(/usr/bin/mktemp)"
trap '/bin/rm -f "$TEMP_RULE"' EXIT

if /usr/bin/sudo /usr/bin/test -e "$RULE_FILE"; then
  print -u2 "Refusing to overwrite existing sudoers file: $RULE_FILE"
  exit 1
fi

print -r -- "$RULE" > "$TEMP_RULE"
/bin/chmod 0440 "$TEMP_RULE"
/usr/bin/sudo /usr/sbin/visudo -cf "$TEMP_RULE"
/usr/bin/sudo /usr/bin/install -o root -g wheel -m 0440 "$TEMP_RULE" "$RULE_FILE"

if ! /usr/bin/sudo /usr/sbin/visudo -c; then
  /usr/bin/sudo /bin/rm -f "$RULE_FILE"
  print -u2 "Sudoers validation failed; the new rule was removed."
  exit 1
fi

print "Installed the current-user-only ChatGPT Awake pmset rule."
print "Allowed commands: pmset -a disablesleep 0 and pmset -a disablesleep 1."
