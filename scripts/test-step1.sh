#!/usr/bin/env bash
# Step 1 walkthrough: drives the test HA helpers so you can watch the debug page.
#   scripts/test-step1.sh            # PAUSE=6 seconds after each step
#   PAUSE=10 scripts/test-step1.sh
#   LONG_OVERRIDE=1 scripts/test-step1.sh   # set override minutes to 30 meanwhile, restore after
set -euo pipefail
HA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ha"
PAUSE="${PAUSE:-6}"

step() { printf '\n== %s\n' "$*"; }
run()  { echo "+ ha $*"; "$HA" "$@" >/dev/null; }
wait_() { sleep "${1:-$PAUSE}"; }

cleanup() {
  "$HA" select input_select.dogs_test_override none >/dev/null 2>&1 || true
  "$HA" select input_select.dogs_test_neighbor_request none >/dev/null 2>&1 || true
  "$HA" select input_select.dogs_test_our_request none >/dev/null 2>&1 || true
  "$HA" set input_number.dogs_test_neighbor_out_minutes 2 >/dev/null 2>&1 || true
  if [ -n "${OLD_OVERRIDE_MIN:-}" ]; then
    "$HA" set input_number.dogs_test_override_minutes "$OLD_OVERRIDE_MIN" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

if [ "${LONG_OVERRIDE:-0}" = 1 ]; then
  OLD_OVERRIDE_MIN="$("$HA" get input_number.dogs_test_override_minutes | python3 -c 'import json,sys; print(float(json.load(sys.stdin)["state"]))')"
  run set input_number.dogs_test_override_minutes 30
fi

step "1. override out        -> neighbor_status: out -> 3"
run select input_select.dogs_test_override out;    wait_
step "2. override inside     -> neighbor_status: inside -> 1"
run select input_select.dogs_test_override inside; wait_
step "3. override none       -> back to cameras/door"
run select input_select.dogs_test_override none;   wait_
step "4. dogs_out event      -> their_out true, countdown starts at 2:00"
run event esphome.dogs_test_dogs_out;              wait_ $((PAUSE + 4))
step "5. dogs_in event       -> their_out false, countdown 0"
run event esphome.dogs_test_dogs_in;               wait_
step "6. neighbor_request    -> sent (1), acknowledged (2), none (0)"
for v in sent acknowledged none; do run select input_select.dogs_test_neighbor_request "$v"; wait_; done
step "7. our_request         -> asked (1), acknowledged (2), none (0)"
for v in asked acknowledged none; do run select input_select.dogs_test_our_request "$v"; wait_; done
step "8. neighbor_out_minutes -> 7, then 2"
run set input_number.dogs_test_neighbor_out_minutes 7; wait_
run set input_number.dogs_test_neighbor_out_minutes 2; wait_
echo; echo "done"
