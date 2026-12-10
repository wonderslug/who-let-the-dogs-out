#!/usr/bin/env bash
# Step 7 walkthrough: the Settings screen (tabs, live effects, the Dogs time in HA, persistence,
# auto-return). Settings opens from the sliders button at the top right of the main screen.
#   scripts/test-step7.sh
# You tap and look; this script drives the test helpers, asks HA (scripts/ha), and reads the
# device log (esphome logs, in the background). Needs the Guition test device (dogs_test_*).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-dog-screen-test-guition}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=dog-screen-test.local for a WG=0 bench build
LOG=$(mktemp -t dogs-step7-log)
SW=input_boolean.dogs_test_neighbor_out
OUR=input_select.dogs_test_our_request
TIMER=timer.dogs_test_neighbor_out
OUT_MIN=input_number.dogs_test_neighbor_out_minutes
FAILS=0

state() { "$HA" get "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])'; }
attr()  { "$HA" get "$1" | python3 -c "import json,sys; print(json.load(sys.stdin)['attributes'].get('$2',''))"; }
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
mark() { wc -l <"$LOG" | tr -d ' '; }
since() { tail -n +"$(($1 + 1))" "$LOG" | sed 's/\x1b\[[0-9;]*m//g'; }
chimes() { since "$1" | grep -E '\]: chime$'; }
count_chimes() { chimes "$1" | wc -l | tr -d ' '; }
expect_chimes() { local n; n=$(count_chimes "$1"); [ "$n" = "$2" ] && pass "$3: $n chime(s)" || fail "$3: $n chime(s), wanted $2"; }
expect_gap() { # mark seconds label
  local gaps
  gaps=$(chimes "$1" | sed -E 's/^\[([0-9:.]+)\].*/\1/' | python3 -c '
import sys
t = [sum(float(x) * m for x, m in zip(l.strip().split(":"), (3600, 60, 1))) for l in sys.stdin if l.strip()]
print(" ".join("%.1f" % (b - a) for a, b in zip(t, t[1:])))')
  if [ -n "$gaps" ] && python3 -c "import sys; g=[float(x) for x in '$gaps'.split()]; sys.exit(0 if all(abs(x-$2)<=2 for x in g) else 1)"; then
    pass "$3: chimes ${gaps}s apart"; else fail "$3: gaps '${gaps}', wanted ${2}s"; fi
}
expect_log() { # mark regex seconds label
  local i=0
  while [ $i -lt "$3" ]; do since "$1" | grep -qE "$2" && { pass "$4"; return 0; }; sleep 1; i=$((i + 1)); done
  fail "$4 (no '$2' in the log)"
}

cleanup() {
  "$HA" select "$OUR" none >/dev/null 2>&1
  "$HA" event esphome.dogs_test_dogs_in '{"source":"test"}' >/dev/null 2>&1
  [ -n "${OLD_OUT_MIN:-}" ] && "$HA" set "$OUT_MIN" "$OLD_OUT_MIN" >/dev/null 2>&1
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "reset: our_request none, your dogs in, out minutes ${OLD_OUT_MIN:-?}; device log: $LOG"
  echo "Put the settings back if you like: Request chime on, Repeat 1 min, Volume 70%, Night mode on"
  echo "10:00 PM - 6:00 AM, Chime at night off, Brightness 80%, Night 15%, Dim after 1 min, Wake on."
  echo "Make sure 'Simulate HA down' (debug page > Network) is off."
}

"$HA" get "$SW" >/dev/null || { echo "cannot reach HA (check .env)"; exit 1; }
OLD_OUT_MIN=$(state "$OUT_MIN")
trap cleanup EXIT
"$HA" select "$OUR" none >/dev/null
start_log
[ -s "$LOG" ] || echo "   (device log is empty so far: $LOG; check 'make logs DEVICE=$DEVICE')"

say "1. The tabs match the mockups"
mkdir -p /tmp/dogs-step7
for t in alerts night screen dogs wifi; do
  (cd "$ROOT" && .venv/bin/python scripts/compare.py "settings-$t" "/tmp/dogs-step7/settings-$t.png")
done
echo "   mockup | preview | difference, in /tmp/dogs-step7/ (run 'make shots' first for fresh ones)"
command -v open >/dev/null && open /tmp/dogs-step7/settings-*.png
check_screen "Do the five previews match their mockups (expected: white slider knob, grayed Wi-Fi links)?"
pause "Open Settings on the device (sliders button) and look through the five tabs"
check_screen "Does the device look like the previews?"

say "2. Alerts: Repeat every, Request chime, Test the chime"
pause "Settings > Alerts: set Repeat every to 30 s, make sure Request chime is on, then Back"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$SW" on
M=$(mark); T0=$(date +%s)
"$HA" select "$OUR" asked >/dev/null
echo "   waiting 65 s"
sleep $(( T0 + 65 - $(date +%s) ))
expect_chimes "$M" 3 "30 s interval over 65 s"
expect_gap "$M" 30 "30 s interval"
pause "Settings > Alerts: turn Request chime OFF (stay on Settings)"
M=$(mark)
echo "   watching 35 s"; sleep 35
expect_chimes "$M" 0 "chime off"
pause "Tap Back: check the main screen"
check_screen "Blue 'Bring yours in?' card, but no pill (clock shown)?"
"$HA" select "$OUR" none >/dev/null
M=$(mark)  # before the pause: the tap happens before Enter
pause "Settings > Alerts: tap Play on 'Test the chime'"
sleep 1
expect_chimes "$M" 1 "test chime"
check_screen "The screen flashed once (blue overlay) and the subtitle now reads 'Played once'?"
pause "Turn Request chime back on"

say "3. Screen: brightness"
pause "Settings > Screen: drag Brightness slowly from 80% down to 0% and back up"
check_screen "The backlight followed the slider while dragging, and stayed visible (not dark) at 0%?"
if since 0 | grep -qE "Brightness: 5%"; then pass "backlight floor 5% reached"; else fail "no 'Brightness: 5%' in the log"; fi

say "4. Dogs: the auto back in time lives in HA"
"$HA" set "$OUT_MIN" 15 >/dev/null; sleep 2
pause "Settings > Dogs: it shows 15 min. Tap + once (20 min)"
wait_state "$OUT_MIN" 20.0 10
"$HA" set "$OUT_MIN" 7 >/dev/null; sleep 2
check_screen "The Dogs tab now shows '7 min'?"
pause "Tap + once (7 is not an option: it must go to 10 min)"
wait_state "$OUT_MIN" 10.0 10

say "5. Dogs: the timer uses the new length"
"$HA" event esphome.dogs_test_dogs_in '{"source":"test"}' >/dev/null; sleep 2
pause "Back to the main screen; tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$TIMER" active 10
d=$(attr "$TIMER" duration); [ "$d" = "0:10:00" ] && pass "timer duration $d" || fail "timer duration '$d', wanted 0:10:00"
"$HA" event esphome.dogs_test_dogs_in '{"source":"test"}' >/dev/null

say "6. Wi-Fi tab"
pause "Settings > Wi-Fi"
check_screen "Wi-Fi row shows the SSID and Strong/OK/Weak in its colour; Link to next door 'Connected' (green); both links grayed out?"
M=$(mark)
pause "Debug page (long-press the clock) > Network > Simulate HA down ON; then open Settings > Wi-Fi again"
expect_log "$M" "offline_reason none -> ha" 45 "offline after the delay"
check_screen "Link to next door now 'Not answering' in orange?"
pause "Debug page > Network > Simulate HA down OFF"

say "7. Settings survive a reboot"
echo "   Change these on the device: Alerts > Volume 40%; Night > Starts 11:00 PM;"
echo "   Screen > Dim after 5 min; Night > Chime at night on."
pause "Done?"
echo "   waiting 2 minutes before the reboot"; sleep 120
pause "Unplug the screen, wait 5 s, plug it back in; press Enter when the main screen is up"
start_log
check_screen "Settings still show Volume 40%, Starts 11:00 PM, Dim after 5 min, Chime at night on?"

say "8. Back to the main screen by itself"
M=$(mark)
pause "Open Settings and do not touch the screen"
echo "   waiting up to 130 s"
expect_log "$M" "settings: 2 min without touches" 130 "returned after 2 minutes idle"
check_screen "Main screen showing?"
pause "Open Settings again and leave it open"
[ "$(state "$SW")" = on ] || { "$HA" event esphome.dogs_test_dogs_out '{"source":"test"}' >/dev/null; sleep 2; }
M=$(mark)
"$HA" select "$OUR" asked >/dev/null
expect_log "$M" "alert: back to the main page" 10 "alert start returned to the main page"
check_screen "Main screen with the blue 'Bring yours in?' card, right away?"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
