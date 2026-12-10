#!/usr/bin/env bash
# Step 3 walkthrough: tap the two main-screen tiles on the test device; HA confirms each check.
#   scripts/test-step3.sh
# You tap and look at the screen; this script asks HA (scripts/ha) what happened and counts the
# automation traces so double events or ignored taps show up. Needs the test device (dogs_test_*).
set -uo pipefail
HA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ha"
SW=input_boolean.dogs_test_neighbor_out
TIMER=timer.dogs_test_neighbor_out
REQ=input_select.dogs_test_neighbor_request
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

# Poll an entity until it has the wanted state (default 15 s).
wait_state() { # entity wanted [seconds]
  local t=${3:-15} i=0 s
  while [ $i -lt $t ]; do s=$(state "$1"); [ "$s" = "$2" ] && { pass "$1 = $2"; return 0; }; sleep 1; i=$((i + 1)); done
  fail "$1 is '$s', wanted '$2'"; return 1
}
# Trace timestamps of the events automation, newest last.
traces() { "$HA" traces "$AUTO" "${1:-5}"; }
last_trace() { traces 1 | cut -d' ' -f1; }
traces_after() { # marker -> count of traces newer than the marker (string compare on ISO time)
  traces 5 | awk -v m="$1" '$1 > m' | wc -l | tr -d ' '
}
expect_traces() { # marker expected label
  sleep 2
  local n; n=$(traces_after "$1")
  if [ "$n" = "$2" ]; then pass "$3: $n new HA trace(s)"; else fail "$3: $n new HA trace(s), wanted $2"; fi
}

cleanup() {
  "$HA" select "$OVR" none >/dev/null 2>&1
  "$HA" select "$REQ" none >/dev/null 2>&1
  "$HA" off "$SW" >/dev/null 2>&1
  echo; echo "reset: override none, request none, neighbor_out off"
}
trap cleanup EXIT

"$HA" get "$SW" >/dev/null || { echo "cannot reach HA (check .env)"; exit 1; }
"$HA" off "$SW" >/dev/null; "$HA" select "$REQ" none >/dev/null

say "1. Override none: the screen shows the current test status"
"$HA" select "$OVR" none >/dev/null; sleep 2
echo "   HA says neighbor_status = $(state sensor.dogs_test_neighbor_status)"
check_screen "Does the card match that status (inside / possibly out / out)?"

say "2. Tap Your dogs ('Letting out')"
M=$(last_trace)
pause "Tap the Your-dogs tile ONCE now"
wait_state "$SW" on
wait_state "$TIMER" active 5
expect_traces "$M" 1 "single tap"
check_screen "Tile shows 'Back in' with ~2:00 counting down (it showed 'Sending…' briefly)?"

say "3. Tap again"
M=$(last_trace)
pause "Tap the Your-dogs tile ONCE more"
wait_state "$SW" off
wait_state "$TIMER" idle 5
expect_traces "$M" 1 "single tap"
check_screen "Tile shows 'Letting out'?"

say "4. HA's timer ends by itself (takes ~2 minutes)"
pause "Tap the Your-dogs tile, then press Enter"
wait_state "$SW" on 10
echo "   waiting for HA's timer (up to 135 s); watch the tile count down to 0:00 and flip by itself"
wait_state "$SW" off 135
sleep 1
check_screen "Tile flipped back to 'Letting out' as soon as HA turned the switch off (not before)?"

say "5. Ask tile while the neighbor is out"
"$HA" select "$OVR" out >/dev/null; "$HA" select "$REQ" none >/dev/null; sleep 2
M=$(last_trace)
pause "Tap the Ask tile ONCE"
wait_state "$REQ" sent
expect_traces "$M" 1 "first tap"
M=$(last_trace)
pause "Tap the Ask tile again, within 3 s"
sleep 2
expect_traces "$M" 0 "second tap (must do nothing)"
"$HA" select "$REQ" none >/dev/null

say "6. Override inside: Ask must do nothing"
"$HA" select "$OVR" inside >/dev/null; sleep 2
M=$(last_trace)
pause "Tap the Ask tile (it looks disabled)"
sleep 2
expect_traces "$M" 0 "tap while inside"
[ "$(state "$REQ")" = none ] && pass "$REQ still none" || fail "$REQ changed"
"$HA" select "$OVR" none >/dev/null

say "7. HA API connection down"
echo "   In HA: Settings > Devices & services > ESPHome > the test device > ⋮ > Disable"
echo "   (or block the device at the router). Wait until the footer changes."
pause "Done?"
check_screen "After ~30 s the 'No connection' screen shows (since step 6; before that the footer said 'Not connected')?"
M=$(last_trace)
pause "Tap both tiles"
expect_traces "$M" 0 "taps while disconnected"
[ "$(state "$SW")" = off ] && pass "$SW still off" || fail "$SW changed"
echo "   Re-enable the device in HA now."
pause "Re-enabled?"
sleep 5
check_screen "Normal screen is back?"

say "8. Last 3 device events in the traces of $AUTO"
# HA's own triggers (timer.finished, ...) have no source; only look at esphome.* events.
OUT=$(traces 10 | grep "event_type=esphome\.dogs_test_" | tail -3); echo "$OUT" | sed 's/^/   /'
if [ "$(echo "$OUT" | grep -c '"source": "screen"')" -eq 3 ]; then pass "all 3 show source: screen"
else fail "fewer than 3 device events, or one lacks source: screen (see data= above)"; fi
echo "   (also: HA > Settings > Automations > Dogs Test Neighbor Events > Traces)"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
