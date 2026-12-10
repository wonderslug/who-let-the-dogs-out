#!/usr/bin/env bash
# Step 6 walkthrough: the "No connection" screen (Wi-Fi / secure link / HA), delay and recovery.
#   scripts/test-step6.sh
# You tap and look at the screen; this script reads the device log (esphome logs, in the
# background) to time the offline delay and see the offline_reason changes, and asks HA
# (scripts/ha) for the dog states. Simulations: long-press the clock -> Network -> "Simulate ...".
# Needs the Guition test device (dogs_test_*; reached at 10.8.10.3 through the tunnel, HOST= to override).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-dog-screen-test-guition}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=dog-screen-test.local for a WG=0 bench build
LOG=$(mktemp -t dogs-step6-log)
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
mark() { wc -l <"$LOG" | tr -d ' '; }
since() { tail -n +"$(($1 + 1))" "$LOG" | sed 's/\x1b\[[0-9;]*m//g'; }
secs() { sed -E 's/^\[([0-9:.]+)\].*/\1/' | python3 -c '
import sys
for l in sys.stdin:
    h, m, s = l.strip().split(":"); print(int(h) * 3600 + int(m) * 60 + float(s))'; }
# Wait (up to N s) for a log line matching a regex after mark; prints the line's time in seconds.
wait_log() { # mark regex seconds
  local i=0 line
  while [ $i -lt "$3" ]; do
    line=$(since "$1" | grep -E "$2" | head -1)
    [ -n "$line" ] && { echo "$line" | secs; return 0; }
    sleep 1; i=$((i + 1))
  done
  return 1
}
expect_log() { # mark regex seconds label
  if wait_log "$1" "$2" "$3" >/dev/null; then pass "$4"; else fail "$4 (no '$2' in the log)"; fi
}
expect_no_log() { # mark regex label
  if since "$1" | grep -qE "$2"; then fail "$3 (log has '$2')"; else pass "$3"; fi
}
# Time from a simulation toggle to the offline screen should be the 30 s delay.
expect_delay() { # mark reason
  local t0 t1
  t0=$(wait_log "$1" '\[sim' 120) || { fail "no simulation toggle in the log"; return; }
  t1=$(wait_log "$1" "offline_reason none -> $2" 45) || { fail "offline_reason never became $2"; return; }
  python3 -c "import sys; d=$t1-$t0; print('   delay %.1f s' % d); sys.exit(0 if 29 <= d <= 33 else 1)" \
    && pass "offline after the 30 s delay" || fail "offline delay not ~30 s"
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
  echo "Make sure every 'Simulate ... down' row on the Network page is off."
}

"$HA" get "$SW" >/dev/null || { echo "cannot reach HA (check .env)"; exit 1; }
OLD_OUT_MIN=$(state "$OUT_MIN")
trap cleanup EXIT
"$HA" set "$OUT_MIN" 10 >/dev/null
reset
start_log
[ -s "$LOG" ] || echo "   (device log is empty so far: $LOG; check 'make logs DEVICE=$DEVICE')"

say "1. Simulated HA outage"
echo "   Open the Network page (long-press the clock -> Network). Leave it open."
pause "Ready?"
M=$(mark)
pause "Tap 'Simulate HA down' (it turns ON), then press Enter and go back to the main screen"
echo "   waiting for the offline screen (30 s)"
expect_delay "$M" ha
expect_no_log "$M" "offline_reason none -> (wifi|tunnel)" "no other layer reported"
check_screen "'No connection' / 'Next door's system isn't answering.', pills Wi-Fi green + Secure link green + Next door orange (WG=0 build: no Secure link pill), footer 'Link is up · waiting for next door…', and no 'Checking…' card before it?"
M=$(mark)
pause "Network page: tap 'Simulate HA down' off, then go back to the main screen"
expect_log "$M" "offline_reason ha -> none" 10 "recovered at once"
check_screen "Normal screen again (status card, tiles, footer)?"

say "2. Simulated Wi-Fi outage"
M=$(mark)
pause "Network page: tap 'Simulate Wi-Fi down' on, then go back to the main screen"
expect_delay "$M" wifi
check_screen "'This screen isn't on your Wi-Fi.', Wi-Fi orange, Secure link and Next door grey, footer 'Check your router, or Settings › Wi-Fi'?"
M=$(mark)
pause "Network page: 'Simulate Wi-Fi down' off, then back to the main screen"
expect_log "$M" "offline_reason wifi -> none" 10 "recovered at once"

say "3. Real HA outage"
echo "   HA: Settings > Devices & services > ESPHome > the dog-screen-test device > ⋮ > Disable."
M=$(mark)
pause "Disabled?"
expect_log "$M" "offline_reason none -> ha" 50 "offline (ha) after the delay"
check_screen "The HA offline screen shows?"
echo "   Now re-enable the device in HA."
M=$(mark)
pause "Re-enabled?"
expect_log "$M" "offline_reason ha -> none" 90 "recovered by itself"
sleep 4
echo "   HA: neighbor_status=$(state sensor.dogs_test_neighbor_status) neighbor_request=$(state input_select.dogs_test_neighbor_request) our_request=$(state "$OUR") neighbor_out=$(state "$SW")"
check_screen "Card, tiles and timer match those HA states (a short 'Checking…' is fine, a stale status is not)?"

say "4. Real Wi-Fi outage"
echo "   Turn off the test Wi-Fi (or block the device at the router). The device log will drop."
pause "Wi-Fi off?"
echo "   wait ~30 s"
check_screen "'This screen isn't on your Wi-Fi.' offline screen shows (Wi-Fi orange)?"
pause "Turn the Wi-Fi back on, wait for the screen to recover, then press Enter"
start_log
check_screen "Back to the normal screen with current states?"

say "5. A blip shorter than 30 s"
M=$(mark)
pause "Network page: 'Simulate HA down' on, wait ~10 s, then off again; then press Enter"
sleep 3
expect_log "$M" '\[sim' 5 "simulation toggled"
expect_no_log "$M" "offline_reason none ->" "no offline screen for a short blip"

say "6. Request alert during an outage"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$SW" on
"$HA" select "$OUR" none >/dev/null; sleep 1
M=$(mark)
"$HA" select "$OUR" asked >/dev/null
expect_log "$M" "alert.*start" 10 "alert started"
M=$(mark)
pause "Network page: 'Simulate HA down' on, then back to the main screen"
expect_log "$M" "alert.*stop" 10 "alert stopped (as soon as the API counts as down)"
expect_log "$M" "offline_reason none -> ha" 45 "offline screen after the delay"
M=$(mark)
pause "Network page: 'Simulate HA down' off, then back to the main screen"
expect_log "$M" "offline_reason ha -> none" 10 "recovered"
if [ "$(state "$OUR")" = asked ]; then
  expect_log "$M" "alert.*start" 10 "alert resumed (request still open in HA)"
else
  echo "   our_request is no longer asked in HA (timer); the alert must not resume"
  expect_no_log "$M" "alert.*start" "alert did not resume"
fi
check_screen "Blue 'Bring yours in?' card back if the request is still open, normal card otherwise?"

say "7. Offline with your dogs out"
[ "$(state "$SW")" = on ] || { pause "Tap the Your-dogs tile ONCE ('Letting out')"; wait_state "$SW" on; }
"$HA" select "$OUR" none >/dev/null
M=$(mark)
pause "Network page: 'Simulate HA down' on, then back to the main screen; wait for the offline screen"
expect_log "$M" "offline_reason none -> ha" 45 "offline"
check_screen "Your-dogs tile shows 'Auto back in --:--' and both tiles are dimmed?"
M=$(mark)
pause "Tap both tiles"
sleep 2
expect_log "$M" "tap: ignored \\(offline screen\\)" 5 "taps ignored"
[ "$(state "$SW")" = on ] && pass "$SW unchanged" || fail "$SW changed"
pause "Network page: 'Simulate HA down' off, then back to the main screen"

say "8. Live build has no simulation"
if (cd "$ROOT" && make build DEVICE=dog-screen-live-guition >/dev/null 2>&1); then
  pass "live build compiles"
  n=$("$ROOT/.venv/bin/esphome" config "$ROOT/devices/dog-screen-live-guition.yaml" 2>/dev/null | grep -c 'sim_\(wifi\|tunnel\|api\)_down')
  m=$(grep -c 'sim_\(wifi\|tunnel\|api\)_down' "$ROOT/devices/.esphome/build/dog-screen-live/src/main.cpp")
  [ "$n" = 0 ] && [ "$m" = 0 ] && pass "no sim_* globals in the live config or generated code" \
    || fail "live build has sim_* (config $n, main.cpp $m)"
else
  fail "live build failed (make build DEVICE=dog-screen-live-guition)"
fi

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
