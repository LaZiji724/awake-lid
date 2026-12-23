#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

if [[ $# -ne 2 ]]; then
  print -u2 "Usage: Tools/run_clamshell_test.sh NAME DURATION_SECONDS"
  print -u2 "Example: Tools/run_clamshell_test.sh testB-30m 1800"
  exit 2
fi

NAME="$1"
DURATION="$2"
if [[ ! "$NAME" =~ '^[A-Za-z0-9._-]+$' || ! "$DURATION" =~ '^[0-9]+$' || "$DURATION" -lt 300 || "$DURATION" -gt 7200 ]]; then
  print -u2 "NAME must be simple text and duration must be 300..7200 seconds."
  exit 2
fi

if ! /usr/bin/pmset -g batt | /usr/bin/grep -q 'AC Power'; then
  print -u2 "Refusing to start: external AC power was not detected."
  exit 1
fi

DISPLAY_COUNT=$(system_profiler SPDisplaysDataType 2>/dev/null | awk '/^[[:space:]]*Resolution:/{count++} END{print count+0}')
if [[ "$DISPLAY_COUNT" -ne 1 ]]; then
  print -u2 "Refusing to start: expected exactly one detected display, found $DISPLAY_COUNT."
  exit 1
fi

OUT_DIR="${TMPDIR:-/tmp}/chatgpt-awake-$NAME-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT_DIR"
HEARTBEAT="$OUT_DIR/heartbeat.jsonl"
PMSET_LOG="$OUT_DIR/pmset.log"
META="$OUT_DIR/metadata.txt"

{
  print "name=$NAME"
  print "duration_seconds=$DURATION"
  print "started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  print "host=$(scutil --get ComputerName 2>/dev/null || true)"
  print "power=$(pmset -g batt | tr '\n' ' ')"
  print "sleep_disabled=$(pmset -g | awk '/SleepDisabled/{print $2; exit}')"
  print "display_count=$DISPLAY_COUNT"
  print "lid_before=$(ioreg -r -k AppleClamshellState -d 1 2>/dev/null | awk -F'= ' '/AppleClamshellState/{print $2; exit}')"
} > "$META"

print "Evidence directory: $OUT_DIR"
print "Keep the lid open until recording starts."
print "After the recorder starts, close the lid and keep the Mac on AC power for $DURATION seconds."
print "The recorder will finish automatically; reopen the lid after the timer ends."
print -n "Press Enter to start recording..."
read -r

START_EPOCH=$(date +%s)
pmset -g log > "$PMSET_LOG"
if [[ ! -x "$ROOT/.build/debug/continuous-execution-test" ]]; then
  print -u2 "Build the project first with: swift build"
  exit 1
fi
"$ROOT/.build/debug/continuous-execution-test" "$HEARTBEAT" 2 "$DURATION" > "$OUT_DIR/recorder.log" 2>&1 &
RECORDER_PID=$!
print "Recorder PID: $RECORDER_PID"
print "Close the lid now."
set +e
wait "$RECORDER_PID"
RECORDER_RESULT=$?
set -e
END_EPOCH=$(date +%s)
pmset -g log >> "$PMSET_LOG"
print "ended_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$META"
print "recorder_exit=$RECORDER_RESULT" >> "$META"

START_ISO=$(/bin/date -ur "$START_EPOCH" +%Y-%m-%dT%H:%M:%SZ)
END_ISO=$(/bin/date -ur "$END_EPOCH" +%Y-%m-%dT%H:%M:%SZ)
set +e
"$ROOT/.build/debug/heartbeat-analyze" "$HEARTBEAT" | tee "$OUT_DIR/heartbeat-report.txt"
HEARTBEAT_RESULT=${pipestatus[1]}
"$ROOT/.build/debug/sleep-log-analyze" "$PMSET_LOG" "$START_ISO" "$END_ISO" | tee "$OUT_DIR/sleep-report.txt"
SLEEP_RESULT=${pipestatus[1]}
set -e

print "Current status:" | tee "$OUT_DIR/final-status.txt"
pmset -g batt | tee -a "$OUT_DIR/final-status.txt"
pmset -g | tee -a "$OUT_DIR/final-status.txt"
system_profiler SPDisplaysDataType >> "$OUT_DIR/final-status.txt"

if [[ "$RECORDER_RESULT" -eq 0 && "$HEARTBEAT_RESULT" -eq 0 && "$SLEEP_RESULT" -eq 0 ]]; then
  print "PASS: heartbeat continuity and sleep-log checks passed. Physical lid notes remain required." | tee "$OUT_DIR/RESULT.txt"
  exit 0
fi
print "FAIL: inspect heartbeat-report.txt and sleep-report.txt." | tee "$OUT_DIR/RESULT.txt"
exit 1
