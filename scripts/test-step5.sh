#!/usr/bin/env bash
# Step 5 walkthrough: the request alert (chime interval, muting, stop conditions, reboot).
#   scripts/test-step5.sh
# You tap and look at the screen; this script drives the test helpers, asks HA (scripts/ha) what
# happened and reads the device log (esphome logs, in the background) to count and time the
# "chime" lines. Settings are changed on the device: the sliders button (top right) opens
# Settings (step 7); night mode is forced with the time offset on the debug page (long-press the
# clock) > Night: Night / Day (step 8, test builds). Needs the Guition test device (dogs_test_*, dog-screen-test.local).
# While it runs, the Your-dogs timer is set to 10 min (2 min for check 5); restored at the end.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-dog-screen-test-guition}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=dog-screen-test.local for a WG=0 bench build
LOG=$(mktemp -t dogs-step5-log)
SW=input_boolean.dogs_test_neighbor_out
OUR=input_select.dogs_test_our_request
OUT_MIN=input_number.dogs_test_neighbor_out_minutes
FAILS=0

state() { "$HA" get "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])'; }
say()   { printf '\n== %s\n' "$*"; }
pass()  { printf '   PASS  %s\n' "$*"; }
fail()  { printf '   FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }
ask()   { local a; read -r -p "   $1 [y/n] " a; [ "$a" = y ]; }
pause() { read -r -p "   $1 (Enter) " _; }
check_screen() { if ask "$1"; then pass "screen: $1"; else fail "screen: $1"; fi; }
wait_state() { # entity wanted [seconds]
  local t=${3:-15} i=0 s
  while [ $i -lt $t ]; do s=$(state "$1"); [ "$s" = "$2" ] && { pass "$1 = $2"; return 0; }; sleep 1; i=$((i + 1)); done
  fail "$1 is '$s', wanted '$2'"; return 1
}

# --- device log ---------------------------------------------------------------
LOGPID=
start_log() {
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  "$ROOT/.venv/bin/esphome" logs --device "$HOST" "$ROOT/devices/$DEVICE.yaml" >>"$LOG" 2>&1 &
  LOGPID=$!
  sleep 8
}
mark() { wc -l <"$LOG" | tr -d ' '; }                      # position in the log
chimes() { tail -n +"$(($1 + 1))" "$LOG" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '\]: chime$'; }
count_chimes() { chimes "$1" | wc -l | tr -d ' '; }
expect_chimes() { # mark expected label
  local n; n=$(count_chimes "$1")
  if [ "$n" = "$2" ]; then pass "$3: $n chime(s)"; else fail "$3: $n chime(s), wanted $2"; fi
}
expect_gap() { # mark seconds label: gaps between chimes since mark are seconds +-2
  local gaps
  gaps=$(chimes "$1" | sed -E 's/^\[([0-9:.]+)\].*/\1/' | python3 -c '
import sys
t = [sum(float(x) * m for x, m in zip(l.strip().split(":"), (3600, 60, 1))) for l in sys.stdin if l.strip()]
print(" ".join("%.1f" % (b - a) for a, b in zip(t, t[1:])))')
  if [ -n "$gaps" ] && python3 -c "import sys; g=[float(x) for x in '$gaps'.split()]; sys.exit(0 if all(abs(x-$2)<=2 for x in g) else 1)"; then
    pass "$3: chimes ${gaps}s apart"
  else fail "$3: gaps '${gaps}', wanted ${2}s"; fi
}

reset() {
  "$HA" select "$OUR" none >/dev/null 2>&1
  "$HA" event esphome.dogs_test_dogs_in '{"source":"test"}' >/dev/null 2>&1
}
cleanup() {
  reset
  [ -n "${OLD_OUT_MIN:-}" ] && "$HA" set "$OUT_MIN" "$OLD_OUT_MIN" >/dev/null 2>&1
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "reset: our_request none, your dogs in, out minutes ${OLD_OUT_MIN:-?}; device log: $LOG"
}
# Your dogs out (tap) and next door asks.
out_and_ask() {
  if [ "$(state "$SW")" != on ]; then
    pause "Tap the Your-dogs tile ONCE ('Letting out')"
    wait_state "$SW" on
  fi
  "$HA" select "$OUR" none >/dev/null; sleep 1
  M=$(mark); T0=$(date +%s)
  "$HA" select "$OUR" asked >/dev/null
  sleep 3
}
since_ask() { # wait until N seconds after the request was made
  local left=$(( T0 + $1 - $(date +%s) )); [ $left -gt 0 ] && sleep $left; return 0
}

"$HA" get "$SW" >/dev/null || { echo "cannot reach HA (check .env)"; exit 1; }
OLD_OUT_MIN=$(state "$OUT_MIN")
trap cleanup EXIT
"$HA" set "$OUT_MIN" 10 >/dev/null
reset
start_log
[ -s "$LOG" ] || echo "   (device log is empty so far: $LOG; check 'make logs DEVICE=$DEVICE')"

say "0. Defaults"
echo "   Settings (sliders button). Expected: Alerts > Request chime on, Repeat every 1 min;"
echo "   Night > Chime at night off; Screen > Wake on request on; debug page > Night: tap Day (night_active no)."
echo "   Change anything that differs, then go back to the main screen."
pause "Done?"

say "1. Request with the 1-minute interval"
out_and_ask
echo "   watch the card flash now and again after 60 s (waiting 65 s)"
since_ask 65
expect_chimes "$M" 2 "1 min interval over 65 s"
expect_gap "$M" 60 "1 min interval"
check_screen "Header pill 'Chiming · 1 min' instead of the clock, and the whole card flashed blue 6 times at each chime?"

say "2. 30-second interval"
"$HA" select "$OUR" none >/dev/null
pause "Settings > Alerts: Repeat every 30 s (tap -), then Back"
out_and_ask
echo "   waiting 65 s"
since_ask 65
expect_chimes "$M" 3 "30 s interval over 65 s"
expect_gap "$M" 30 "30 s interval"

say "3. On it stops the alert"
pause "Tap On it"
M=$(mark)
wait_state "$OUR" acknowledged
check_screen "Pill gone, clock back, no more pulsing?"
echo "   watching for 35 s"; sleep 35
expect_chimes "$M" 0 "after On it"

say "4. Back in stops the alert"
out_and_ask
pause "Tap the Your-dogs tile ('Back in'), not On it"
M=$(mark)
wait_state "$SW" off
wait_state "$OUR" none
echo "   watching for 35 s"; sleep 35
expect_chimes "$M" 0 "after Back in"

say "5. HA's 2-minute timer ends it"
"$HA" set "$OUT_MIN" 2 >/dev/null
out_and_ask
echo "   waiting for HA to turn the switch off (up to 135 s); do not tap"
wait_state "$SW" off 135
M=$(mark)
wait_state "$OUR" none 10
check_screen "Alert stopped (pill gone, card back to normal)?"
echo "   watching for 35 s"; sleep 35
expect_chimes "$M" 0 "after the timer"
"$HA" set "$OUT_MIN" 10 >/dev/null

say "6. Once"
pause "Settings > Alerts: Repeat every Once (tap + until it stops), then Back"
out_and_ask
echo "   watching for 40 s"; since_ask 40
expect_chimes "$M" 1 "once"
check_screen "Pill says 'Chiming · once' and is still there?"
"$HA" select "$OUR" none >/dev/null; sleep 2
check_screen "Pill gone after the request cleared?"

say "7. Chime off"
pause "Settings > Alerts: Request chime off, then Back"
out_and_ask
since_ask 10
expect_chimes "$M" 0 "chime off"
check_screen "Blue 'Bring yours in?' card, but no pill (clock shown) and no flashing?"
"$HA" select "$OUR" none >/dev/null

say "8. Night mode"
pause "Settings: Alerts > Request chime on, Night > Chime at night off; debug page > Night: tap Night (night_active YES); then back to the main screen"
out_and_ask
since_ask 10
expect_chimes "$M" 0 "night, night chime off"
check_screen "Blue card, no pill, no flashing?"
M=$(mark)
pause "Settings > Night: Chime at night on, then Back"
sleep 3
expect_chimes "$M" 1 "night chime turned on"
check_screen "Pill 'Chiming · once' back, and the card flashed?"

say "9. Reboot during the request"
echo "   Settings now: Chime on, Every once, Night chime on, night by the time offset (saved)."
echo "   A fresh request now (HA clears it after 2 min, so reboot right away)."
out_and_ask
echo "   Unplug the screen, wait 5 s and plug it back in. Watch it boot: once HA has"
echo "   connected, the blue card and the pill should come back and the card flash (one chime)."
pause "Plugged back in and the main screen is up?"
start_log
[ "$(state "$OUR")" = asked ] && pass "$OUR still asked" || fail "$OUR is $(state "$OUR")"
check_screen "After boot: blue card, pill 'Chiming · once', and the card flashed (one chime)?"
check_screen "Settings: Request chime on, Repeat every Once, Chime at night on; debug > Night: night_active YES (offset kept)? Then tap Reset there."

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
