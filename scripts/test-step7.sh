#!/usr/bin/env bash
# Step 7 walkthrough: the Settings screen (tabs, live effects, the Dogs times (held by the screen, visible in HA), persistence,
# auto-return). Settings opens from the sliders button at the top right of the main screen.
#   scripts/test-step7.sh
# You tap and look; this script drives the screen's ask_bring_in action, asks HA (scripts/ha), and
# reads the device log (esphome logs, in the background). Needs the bench device (wltdo-test-bench;
# entity names in scripts/lib/bench.sh).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-wltdo-test-bench-guition}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=wltdo-test-bench.local for a WG=0 bench build
LOG=$(mktemp -t dogs-step7-log)
. "$ROOT/scripts/lib/bench.sh"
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
  [ -n "${OLD_OUT_MIN:-}" ] && "$HA" set "$BACK_IN_MIN" "$OLD_OUT_MIN" >/dev/null 2>&1
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "reset: back in ${OLD_OUT_MIN:-?} min; device log: $LOG"
  [ "$(state "$DOGS")" = inside ] || echo "The dogs are still $(state "$DOGS"): tap Back in on the screen."
  echo "Put the settings back if you like: Request chime on, Repeat 1 min, Volume 70%, Night mode on"
  echo "10:00 PM - 6:00 AM, Chime at night off, Brightness 80%, Night 15%, Dim after 1 min, Wake on."
  echo "Make sure 'Simulate HA down' (debug page > Network) is off."
}

"$HA" get "$DOGS" >/dev/null || { echo "cannot reach HA or the bench entities (check .env, BENCH in scripts/lib/bench.sh)"; exit 1; }
OLD_OUT_MIN=$(state "$BACK_IN_MIN" | cut -d. -f1)
trap cleanup EXIT
ensure_inside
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
ensure_out
M=$(mark); T0=$(date +%s)
ask_bring_in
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
pause "Tap the Your-dogs tile ONCE ('Back in') to clear the request"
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

say "4. Dogs: the auto back in time is held by the screen and shown in HA"
"$HA" set "$BACK_IN_MIN" 15 >/dev/null; sleep 2
pause "Settings > Dogs: it shows 15 min. Tap + once (20 min)"
wait_state "$BACK_IN_MIN" 20.0 10
"$HA" set "$BACK_IN_MIN" 7 >/dev/null; sleep 2
check_screen "The Dogs tab now shows '7 min'?"
pause "Tap + once (7 is not an option: it must go to 10 min)"
wait_state "$BACK_IN_MIN" 10.0 10

say "5. Dogs: the countdown uses the new length"
pause "Back to the main screen; tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$DOGS" out 10
# back_in_at is the end of the countdown: about 10 min from now.
left=$(python3 - "$(state "$BACK_IN_AT")" <<'PY'
import datetime, sys
t = datetime.datetime.fromisoformat(sys.argv[1])
print(round((t - datetime.datetime.now(datetime.timezone.utc)).total_seconds() / 60, 1))
PY
)
python3 -c "import sys; sys.exit(0 if 9 <= float('$left') <= 10.1 else 1)" 2>/dev/null \
  && pass "back_in_at is $left min ahead" || fail "back_in_at is '$left' min ahead, wanted ~10"
pause "Tap the Your-dogs tile ONCE ('Back in')"
wait_state "$DOGS" inside 10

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
ensure_out
M=$(mark)
ask_bring_in
expect_log "$M" "alert: back to the main page" 10 "alert start returned to the main page"
check_screen "Main screen with the blue 'Bring yours in?' card, right away?"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
