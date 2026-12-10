#!/usr/bin/env bash
# Step 8 walkthrough: night mode and dimming (idle dim, first touch only wakes, what wakes the
# screen by day / at night, night transitions, sliders, reboot at night, live build is clean).
#   scripts/test-step8.sh
# You tap and look; this script drives the test helpers, asks HA (scripts/ha, automation traces)
# and reads the device log (esphome logs, in the background): "dim (", "wake_screen: <reason>",
# "night_active -> N", "backlight ... -> N%". The debug night page: long-press the header clock,
# then "Night". Its time offset (test builds only) moves the clock used for night mode:
# -60 / +60 / Reset, and Night / Day (jump 30 min into the window / to noon).
# Needs the Guition test device (dogs_test_*, dog-screen-test.local).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-dog-screen-test-guition}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=dog-screen-test.local for a WG=0 bench build
LOG=$(mktemp -t dogs-step8-log)
SW=input_boolean.dogs_test_neighbor_out
OUR=input_select.dogs_test_our_request
OVR=input_select.dogs_test_override
AUTO=automation.dogs_test_neighbor_events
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
traces_after() { "$HA" traces "$AUTO" 5 | awk -v m="$1" '$1 > m' | wc -l | tr -d ' '; }
now_iso() { python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).isoformat())'; }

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
expect_log() { # mark regex seconds label
  local i=0
  while [ $i -lt "$3" ]; do since "$1" | grep -qE -e "$2" && { pass "$4"; return 0; }; sleep 1; i=$((i + 1)); done
  fail "$4 (no '$2' in the log)"
}
expect_no_log() { # mark regex seconds label
  sleep "$3"
  if since "$1" | grep -qE -e "$2"; then fail "$4 (log: $(since "$1" | grep -E -e "$2" | head -1))"; else pass "$4"; fi
}
wait_dim() { # label  (Dim after 30 s: allow 40 s)
  local m; m=$(mark)
  echo "   do not touch the screen (up to 40 s)"
  expect_log "$m" 'dim \(no touches' 40 "$1: dimmed"
}

cleanup() {
  "$HA" select "$OUR" none >/dev/null 2>&1
  "$HA" select "$OVR" none >/dev/null 2>&1
  "$HA" event esphome.dogs_test_dogs_in '{"source":"test"}' >/dev/null 2>&1
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "reset: our_request none, override none, your dogs in; device log: $LOG"
  echo "On the device: debug night page > Reset (time offset 0), and Settings back to Night 10:00 PM -"
  echo "6:00 AM, Chime at night off, Brightness 80%, Night 15%, Dim after 1 min, Wake on request on."
}

"$HA" get "$SW" >/dev/null || { echo "cannot reach HA (check .env)"; exit 1; }
trap cleanup EXIT
"$HA" select "$OUR" none >/dev/null
"$HA" select "$OVR" none >/dev/null
"$HA" off "$SW" >/dev/null
start_log
[ -s "$LOG" ] || echo "   (device log is empty so far: $LOG; check 'make logs DEVICE=$DEVICE')"

say "0. Setup"
echo "   Settings > Night: Night mode on, 10:00 PM - 6:00 AM, Chime at night off."
echo "   Settings > Screen: Brightness 80%, Night brightness 15%, Dim after 30 s, Wake on request on."
echo "   Debug night page (long-press the clock > Night): tap Day, so it is day whatever the time."
echo "   Then Back to the main screen."
pause "Done?"

say "1. Day: dims after 30 s; the first tap only wakes"
wait_dim "day, 30 s"
check_screen "Faded (400 ms) to a dim screen (idle level 20%)?"
M=$(mark); T=$(now_iso)
pause "Tap the Your-dogs tile ONCE (right tile), then wait"
expect_log "$M" 'wake_screen: touch' 10 "tap woke the screen"
sleep 3
if since "$M" | grep -qE '\]: tap: '; then fail "wake tap reached a button: $(since "$M" | grep -E '\]: tap: ' | head -1)"; else pass "no tap reached the tiles (log)"; fi
n=$(traces_after "$T"); [ "$n" = 0 ] && pass "no new HA trace" || fail "$n new HA trace(s) after the wake tap"
[ "$(state "$SW")" = off ] && pass "$SW still off" || fail "$SW changed"
check_screen "Faded back to full brightness (80%), and the tile did not show 'Sending…'?"
M=$(mark); T=$(now_iso)
pause "Tap the Your-dogs tile again"
expect_log "$M" 'tap: your dogs -> dogs_out' 10 "second tap works"
wait_state "$SW" on
sleep 2; n=$(traces_after "$T"); [ "$n" = 1 ] && pass "1 new HA trace" || fail "$n new HA trace(s), wanted 1"
"$HA" event esphome.dogs_test_dogs_in '{"source":"test"}' >/dev/null; wait_state "$SW" off

say "2. Dim after Never"
pause "Settings > Screen: Dim after Never (tap + until it stops), then Back"
M=$(mark)
echo "   do not touch the screen for 5 minutes (waiting 310 s)"
expect_no_log "$M" 'dim \(no touches' 310 "no dim in 5 min with Never"
check_screen "Still at full brightness?"
pause "Settings > Screen: Dim after 30 s again, then Back"

say "3. Into the night window with the time offset"
pause "Debug night page: tap +60 until the night clock is between 10:00 PM and 6:00 AM, or tap Night (stay on this page)"
M=$(mark)
expect_log "$M" 'night_active -> 1' 35 "night_active true within 30 s"
expect_log "$M" '-> 15% \(night' 5 "faded to night_brightness"
check_screen "Debug night page: night_active YES, active_level 15%, backlight 15%, and the screen faded down?"
pause "Back to the main screen"

say "4. Night, dimmed: a status change does not wake"
wait_dim "night"
check_screen "Very dim now (idle level 5%)?"
M=$(mark)
"$HA" select "$OVR" out >/dev/null
expect_log "$M" 'dogs: status=3' 10 "status out reached the device"
expect_no_log "$M" 'wake_screen' 8 "no wake at night for a status change"
check_screen "Still dim (the card changed to 'out' underneath)?"

say "5. Night, dimmed: a request alert wakes (to night brightness), chime muted"
"$HA" on "$SW" >/dev/null; wait_state "$SW" on
wait_dim "night"
M=$(mark)
"$HA" select "$OUR" asked >/dev/null
expect_log "$M" 'wake_screen: request alert' 10 "request alert woke the screen"
expect_log "$M" '-> 15% \(night\)' 5 "woke to night_brightness"
if since "$M" | grep -qE -- '-> (80|100)%'; then fail "went to day brightness at night"; else pass "never at day brightness"; fi
sleep 3
if since "$M" | grep -qE '\]: chime$'; then fail "chimed at night with Chime at night off"; else pass "no chime (night, chime muted)"; fi
check_screen "Blue 'Bring yours in?' card at night brightness, no 'Chiming' pill, no flashing?"
"$HA" select "$OUR" none >/dev/null
pause "Settings > Screen: Wake on request OFF, then Back to the main screen"
wait_dim "night, wake on request off"
M=$(mark)
"$HA" select "$OUR" asked >/dev/null
expect_log "$M" 'alert.*start' 10 "alert started"
expect_no_log "$M" 'wake_screen' 5 "no wake with Wake on request off"
check_screen "Still dim?"
"$HA" select "$OUR" none >/dev/null
pause "Tap once to wake, Settings > Screen: Wake on request ON, then Back"

say "6. Day, dimmed: a status change wakes"
pause "Debug night page: tap Day, then Back to the main screen"
wait_dim "day"
M=$(mark)
"$HA" select "$OVR" inside >/dev/null
expect_log "$M" 'wake_screen: news by day' 10 "status change woke the screen by day"
expect_log "$M" '-> 80% \(day\)' 5 "woke to day brightness"
check_screen "Back at full brightness showing 'inside'?"

say "7. Changing the night window applies at once"
pause "Debug night page: tap Night (night clock 10:30 PM), then Back"
sleep 2
M=$(mark)
pause "Settings > Night: Starts 11:00 PM (tap + once), so 10:30 PM is outside the window"
expect_log "$M" 'night_active -> 0' 35 "night ended within 30 s of the change"
check_screen "Faded up to day brightness (80%) with no reboot?"
pause "Settings > Night: Starts 10:00 PM again, then Back; debug night page: tap Day, then Back"

say "8. Brightness slider: live, and no dimming while dragging"
M=$(mark)
pause "Settings > Screen: keep dragging the Brightness slider slowly back and forth for 40 s, then let go and press Enter"
if since "$M" | grep -qE 'dim \(no touches'; then fail "dimmed while dragging"; else pass "no dim while dragging"; fi
check_screen "Brightness followed the slider live?"
pause "Set Brightness back to 80%, then Back"

say "9. Reboot at night"
pause "Debug night page: tap Night (the offset is saved), then Back"
echo "   Unplug the screen, wait 5 s and plug it back in. Watch it boot: it must never be"
echo "   at full brightness beyond the first second or so, and end at night brightness (15%)."
pause "Plugged back in and the main screen is up?"
M=$(mark)
start_log
expect_log "$M" 'night_active -> 1' 30 "night after the reboot (offset kept)"
check_screen "Stayed dim through the boot and is at night brightness now?"
pause "Debug night page: tap Reset (offset 0), then Back"

say "10. The live build has no time offset / simulation code"
( cd "$ROOT" && make build DEVICE=dog-screen-live-guition >/tmp/dogs-step8-live.log 2>&1 ) \
  && pass "live build compiles" || fail "live build failed (/tmp/dogs-step8-live.log)"
SRC="$ROOT/devices/.esphome/build/dog-screen-live/src/main.cpp"
hits=$(grep -cE 'sim_time_offset|sim_night|night_sim|sim_wifi_down|sim_tunnel_down|sim_api_down|dbgnt_sim' "$SRC")
[ "$hits" = 0 ] && pass "no simulation code in $SRC" || fail "$hits simulation line(s) in $SRC"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
