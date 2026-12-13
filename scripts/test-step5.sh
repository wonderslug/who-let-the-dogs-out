#!/usr/bin/env bash
# Step 5 walkthrough: the request alert (chime interval, muting, stop conditions, reboot).
#   scripts/test-step5.sh
# You tap and look at the screen; this script drives the screen's ask_bring_in action, asks HA
# (scripts/ha) what the screen published and reads the device log (esphome logs, in the background) to count and time the
# "chime" lines. Settings are changed on the device: the sliders button (top right) opens
# Settings (step 7); night mode is forced with the time offset on the debug page (long-press the
# clock) > Night: Night / Day (step 8, test builds). Needs the bench device (wltdo-test-bench; entity names in
# scripts/lib/bench.sh). While it runs, the screen's Back in time is 10 min and our request time 2 min
# (1 min for check 5); both are restored at the end.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-wltdo-test-bench-guition}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=wltdo-test-bench.local for a WG=0 bench build
LOG=$(mktemp -t dogs-step5-log)
. "$ROOT/scripts/lib/bench.sh"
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
  ensure_inside
}
cleanup() {
  [ -n "${OLD_OUT_MIN:-}" ] && "$HA" set "$BACK_IN_MIN" "$OLD_OUT_MIN" >/dev/null 2>&1
  [ -n "${OLD_OUR_MIN:-}" ] && "$HA" set "$OUR_REQUEST_MIN" "$OLD_OUR_MIN" >/dev/null 2>&1
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "reset: back in ${OLD_OUT_MIN:-?} min, our request ${OLD_OUR_MIN:-?} min; device log: $LOG"
  [ "$(state "$DOGS")" = inside ] || echo "The dogs are still $(state "$DOGS"): tap Back in on the screen."
}
# Your dogs out (tap) and next door asks (HA action). Starts from a clean request: if one is
# still open, Back in (tap) clears it.
out_and_ask() {
  if [ "$(state "$OUR_REQ")" != none ]; then ensure_inside; fi
  ensure_out
  M=$(mark); T0=$(date +%s)
  ask_bring_in
  wait_state "$OUR_REQ" asked 10
  sleep 3
}
since_ask() { # wait until N seconds after the request was made
  local left=$(( T0 + $1 - $(date +%s) )); [ $left -gt 0 ] && sleep $left; return 0
}

"$HA" get "$DOGS" >/dev/null || { echo "cannot reach HA or the bench entities (check .env, BENCH in scripts/lib/bench.sh)"; exit 1; }
OLD_OUT_MIN=$(state "$BACK_IN_MIN" | cut -d. -f1)
OLD_OUR_MIN=$(state "$OUR_REQUEST_MIN" | cut -d. -f1)
trap cleanup EXIT
"$HA" set "$BACK_IN_MIN" 10 >/dev/null
"$HA" set "$OUR_REQUEST_MIN" 2 >/dev/null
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
pause "Settings > Alerts: Repeat every 30 s (tap -), then Back (the next step asks you to tap Back in, then Letting out)"
out_and_ask
echo "   waiting 65 s"
since_ask 65
expect_chimes "$M" 3 "30 s interval over 65 s"
expect_gap "$M" 30 "30 s interval"

say "3. On it stops the alert"
pause "Tap On it"
M=$(mark)
wait_state "$OUR_REQ" acknowledged
check_screen "Pill gone, clock back, no more pulsing?"
echo "   watching for 35 s"; sleep 35
expect_chimes "$M" 0 "after On it"

say "4. Back in stops the alert"
out_and_ask
pause "Tap the Your-dogs tile ('Back in'), not On it"
M=$(mark)
wait_state "$DOGS" inside
wait_state "$OUR_REQ" none
echo "   watching for 35 s"; sleep 35
expect_chimes "$M" 0 "after Back in"

say "5. The screen's 1-minute request time ends it"
"$HA" set "$OUR_REQUEST_MIN" 1 >/dev/null
out_and_ask
echo "   waiting for the screen to expire the request (up to 75 s); do not tap"
wait_state "$OUR_REQ" none 75
M=$(mark)
check_screen "Alert stopped (pill gone, card back to normal, your dogs still out)?"
echo "   watching for 35 s"; sleep 35
expect_chimes "$M" 0 "after the request expired"
"$HA" set "$OUR_REQUEST_MIN" 2 >/dev/null

say "6. Once"
pause "Settings > Alerts: Repeat every Once (tap + until it stops), then Back"
out_and_ask
echo "   watching for 40 s"; since_ask 40
expect_chimes "$M" 1 "once"
check_screen "Pill says 'Chiming · once' and is still there?"
pause "Tap the Your-dogs tile ONCE ('Back in') to clear the request"
wait_state "$OUR_REQ" none 10
check_screen "Pill gone after the request cleared?"

say "7. Chime off"
pause "Settings > Alerts: Request chime off, then Back"
out_and_ask
since_ask 10
expect_chimes "$M" 0 "chime off"
check_screen "Blue 'Bring yours in?' card, but no pill (clock shown) and no flashing?"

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
echo "   A fresh request now (the screen drops it after 2 min, so reboot right away)."
out_and_ask
echo "   Unplug the screen, wait 5 s and plug it back in. Watch it boot: once HA has"
echo "   connected, the blue card and the pill should come back and the card flash (one chime)."
pause "Plugged back in and the main screen is up?"
start_log
[ "$(state "$OUR_REQ")" = asked ] && pass "$OUR_REQ still asked (saved on the screen)" || fail "$OUR_REQ is $(state "$OUR_REQ")"
check_screen "After boot: blue card, pill 'Chiming · once', and the card flashed (one chime)?"
check_screen "Settings: Request chime on, Repeat every Once, Chime at night on; debug > Night: night_active YES (offset kept)? Then tap Reset there."

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
