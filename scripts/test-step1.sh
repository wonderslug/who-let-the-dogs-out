#!/usr/bin/env bash
# Step 1 walkthrough: drives the test HA helpers and the bench screen's actions so you can watch
# the debug page. The dogs themselves change only by tapping the screen, so it asks for 2 taps.
#   scripts/test-step1.sh            # PAUSE=6 seconds after each step
#   PAUSE=10 scripts/test-step1.sh
#   LONG_OVERRIDE=1 scripts/test-step1.sh   # set override minutes to 30 meanwhile, restore after
# Entity names of the bench screen: scripts/lib/bench.sh (BENCH=... to override).
set -euo pipefail
HA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ha"
. "$(dirname "$HA")/lib/bench.sh"
PAUSE="${PAUSE:-6}"

step() { printf '\n== %s\n' "$*"; }
run()  { echo "+ ha $*"; "$HA" "$@" >/dev/null; }
wait_() { sleep "${1:-$PAUSE}"; }
state() { "$HA" get "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])'; }
pause() { read -r -p "   $1 (Enter) " _; }

cleanup() {
  "$HA" select "$OVR" none >/dev/null 2>&1 || true
  "$HA" set "$BACK_IN_MIN" "${OLD_BACK_IN_MIN:-10}" >/dev/null 2>&1 || true
  if [ -n "${OLD_OVERRIDE_MIN:-}" ]; then
    "$HA" set input_number.dogs_test_override_minutes "$OLD_OVERRIDE_MIN" >/dev/null 2>&1 || true
  fi
  clear_request_to_us 2>/dev/null || true
  echo; echo "reset: override none, request to us cleared; if the dogs are not inside, tap Back in on the screen"
}
trap cleanup EXIT

OLD_BACK_IN_MIN="$(state "$BACK_IN_MIN" | cut -d. -f1)"
if [ "${LONG_OVERRIDE:-0}" = 1 ]; then
  OLD_OVERRIDE_MIN="$("$HA" get input_number.dogs_test_override_minutes | python3 -c 'import json,sys; print(float(json.load(sys.stdin)["state"]))')"
  run set input_number.dogs_test_override_minutes 30
fi

step "1. override out        -> neighbor_status: out -> 3"
run select "$OVR" out;    wait_
step "2. override inside     -> neighbor_status: inside -> 1"
run select "$OVR" inside; wait_
step "3. override none       -> back to cameras/door"
run select "$OVR" none;   wait_
step "4. Letting out (tap)   -> $DOGS out, countdown starts at ${OLD_BACK_IN_MIN}:00"
pause "Tap the Your-dogs tile ONCE ('Letting out')"; wait_
echo "   dogs: $(state "$DOGS"), back_in_at: $(state "$BACK_IN_AT")"
step "5. ask_bring_in action -> our request asked (1), alert on the screen"
run call "${ACT}_ask_bring_in";                      wait_
echo "   our request: $(state "$OUR_REQ")"
step "6. Back in (tap)       -> dogs inside, our request none (0)"
pause "Tap the Your-dogs tile ONCE ('Back in')"; wait_
echo "   dogs: $(state "$DOGS"), our request: $(state "$OUR_REQ")"
step "7. request to us       -> sent (1, tap Ask), acknowledged (2, action), none (0)"
run select "$OVR" out; wait_
pause "Tap the Ask tile ONCE"; wait_
echo "   request to us: $(state "$REQ_TO_US")"
run call "${ACT}_acknowledge_request";               wait_
echo "   request to us: $(state "$REQ_TO_US")"
run select "$OVR" inside;                          wait_
echo "   request to us: $(state "$REQ_TO_US")"
step "8. back_in_minutes     -> 7, then $OLD_BACK_IN_MIN"
run set "$BACK_IN_MIN" 7; wait_
run set "$BACK_IN_MIN" "$OLD_BACK_IN_MIN"; wait_
echo; echo "done"
