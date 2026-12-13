#!/usr/bin/env bash
# Step 3 walkthrough: tap the two main-screen tiles on the test device; HA confirms each check.
#   scripts/test-step3.sh
# You tap and look at the screen; this script asks HA (scripts/ha) what the screen published and
# counts the traces of the request-event automation, so a missing or doubled event, or a tap that
# should be ignored, shows up. Needs the bench device (wltdo-test-bench; names in scripts/lib/bench.sh).
# The dogs buttons are local to the screen (no HA event); only the Ask tile reaches HA.
set -uo pipefail
HA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ha"
. "$(dirname "$HA")/lib/bench.sh"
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
  "$HA" set "$BACK_IN_MIN" "${OLD_BACK_IN_MIN:-10}" >/dev/null 2>&1
  "$HA" set "$POSSIBLY_MIN" "${OLD_POSSIBLY_MIN:-5}" >/dev/null 2>&1
  clear_request_to_us
  echo; echo "reset: override none, request to us cleared, back in ${OLD_BACK_IN_MIN:-?} min, possibly out ${OLD_POSSIBLY_MIN:-?} min"
  [ "$(state "$DOGS")" = inside ] || echo "The dogs are still $(state "$DOGS"): tap Back in on the screen."
}
trap cleanup EXIT

"$HA" get "$DOGS" >/dev/null || { echo "cannot reach HA or the bench entities (check .env, BENCH in scripts/lib/bench.sh)"; exit 1; }
OLD_BACK_IN_MIN=$(state "$BACK_IN_MIN" | cut -d. -f1)
OLD_POSSIBLY_MIN=$(state "$POSSIBLY_MIN" | cut -d. -f1)
"$HA" select "$OVR" none >/dev/null
clear_request_to_us
ensure_inside

say "1. Override none: the screen shows the current test status"
"$HA" select "$OVR" none >/dev/null; sleep 2
echo "   HA says neighbor_status = $(state sensor.dogs_test_neighbor_status)"
check_screen "Does the card match that status (inside / possibly out / out)?"

say "2. Tap Your dogs ('Letting out'): local, no HA wait"
M=$(last_trace)
pause "Tap the Your-dogs tile ONCE now"
wait_state "$DOGS" out 5
b=$(state "$BACK_IN_AT"); [ "$b" != unknown ] && [ "$b" != unavailable ] && pass "back_in_at set ($b)" || fail "back_in_at is '$b'"
expect_traces "$M" 0 "dogs tap (no HA event)"
check_screen "Tile shows 'Back in' with ~${OLD_BACK_IN_MIN}:00 counting down at once (no 'Sending…')?"

say "3. Tap again"
pause "Tap the Your-dogs tile ONCE more"
wait_state "$DOGS" inside 5
wait_state "$BACK_IN_AT" unknown 5
check_screen "Tile shows 'Letting out'?"

say "4. The countdown ends by itself on the screen (back in 1 min, then possibly out 1 min; ~2 min)"
"$HA" set "$BACK_IN_MIN" 1 >/dev/null; "$HA" set "$POSSIBLY_MIN" 1 >/dev/null
pause "Tap the Your-dogs tile, then press Enter"
wait_state "$DOGS" out 10
echo "   waiting for the countdown (up to 75 s); watch the tile count down to 0:00"
wait_state "$DOGS" possibly_out 75
check_screen "Tile reads 'YOUR DOGS · MAYBE OUT' and offers 'Back in'?"
echo "   waiting for possibly out to end (up to 75 s)"
wait_state "$DOGS" inside 75
check_screen "Tile is back to 'Letting out'?"
"$HA" set "$BACK_IN_MIN" "$OLD_BACK_IN_MIN" >/dev/null; "$HA" set "$POSSIBLY_MIN" "$OLD_POSSIBLY_MIN" >/dev/null

say "5. Ask tile while the neighbor is out"
"$HA" select "$OVR" out >/dev/null; sleep 2
M=$(last_trace)
pause "Tap the Ask tile ONCE"
wait_state "$REQ_TO_US" sent
expect_traces "$M" 1 "first tap"
M=$(last_trace)
pause "Tap the Ask tile again, within 3 s"
sleep 2
expect_traces "$M" 0 "second tap (must do nothing)"
clear_request_to_us

say "6. Override inside: Ask must do nothing"
"$HA" select "$OVR" inside >/dev/null; sleep 2
M=$(last_trace)
pause "Tap the Ask tile (it looks disabled)"
sleep 2
expect_traces "$M" 0 "tap while inside"
[ "$(state "$REQ_TO_US")" = none ] && pass "$REQ_TO_US still none" || fail "$REQ_TO_US changed"
"$HA" select "$OVR" none >/dev/null

say "7. HA API connection down: Ask is blocked, the dogs tile keeps working"
echo "   In HA: Settings > Devices & services > ESPHome > the test device > ⋮ > Disable"
echo "   (or block the device at the router). Wait until the footer changes."
pause "Done?"
check_screen "After ~30 s the 'No connection' screen shows (since step 6; before that the footer said 'Not connected')?"
M=$(last_trace)
pause "Tap the Ask tile"
expect_traces "$M" 0 "Ask while disconnected"
pause "Tap the Your-dogs tile ONCE ('Letting out'), then ONCE more ('Back in')"
check_screen "Both taps worked on the screen (it counted down, then went back to 'Letting out')?"
echo "   Re-enable the device in HA now."
pause "Re-enabled?"
sleep 5
check_screen "Normal screen is back?"
[ "$(state "$DOGS")" = inside ] && pass "HA caught up: $DOGS inside" || fail "$DOGS is $(state "$DOGS"), wanted inside"

say "8. Last 3 request events in the traces of $AUTO"
# Only esphome.* events carry a source; steps 5 and 6 made the Ask event and its clearing.
OUT=$(traces 10 | grep "event_type=$EV_REQUEST" | tail -3); echo "$OUT" | sed 's/^/   /'
if [ -n "$OUT" ] && [ "$(echo "$OUT" | grep -c '"source": "screen"')" -eq "$(echo "$OUT" | wc -l | tr -d ' ')" ]; then pass "every event shows source: screen"
else fail "no request event, or one lacks source: screen (see data= above)"; fi
echo "   (also: HA > Settings > Automations > Dogs Test Screen Request Phones > Traces)"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
