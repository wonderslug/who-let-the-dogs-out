# shellcheck shell=bash disable=SC2034
# Shared by the guided test scripts (source it, do not run it). Names the bench screen's
# entities in HA, in ONE place. Needs $HA (path of scripts/ha) set by the caller.
#
# The bench device is wltdo-test-bench (devices/wltdo-test-bench-guition.yaml). HA gives its
# entities the area as a prefix. If the area or device name differs, override the one variable:
#   BENCH=sensor.<area>_wltdo_test_bench scripts/test-step4.sh
# ACT (the device's API actions in HA) only follows the device name:
#   ACT=esphome.wltdo_test_<neighbor>
BENCH=${BENCH:-sensor.whole_house_wltdo_test_bench}
ACT=${ACT:-esphome.wltdo_test_bench}
BENCH_NUM=number.${BENCH#sensor.}

# What the screen exposes (common/household.yaml)
DOGS=${BENCH}_dogs                      # inside | possibly_out | out
REQ_TO_US=${BENCH}_request_to_us        # none | sent | acknowledged (the Ask tile)
REQ_TO_US_AT=${BENCH}_request_to_us_at
OUR_REQ=${BENCH}_our_request            # none | asked | acknowledged (Bring yours in? / On it)
NEIGHBOR_NAME=${BENCH}_neighbor_name
BACK_IN_AT=${BENCH}_back_in_at
BACK_IN_MIN=${BENCH_NUM}_back_in_minutes
POSSIBLY_MIN=${BENCH_NUM}_possibly_out_minutes
REQUEST_MIN=${BENCH_NUM}_request_minutes
OUR_REQUEST_MIN=${BENCH_NUM}_our_request_minutes

# What HA adds on top (the dogs_test_* items)
OVR=input_select.dogs_test_override
EV_REQUEST=esphome.dogs_test_request    # fired by the screen: neighbor, name, state, source: screen
AUTO=automation.dogs_test_screen_request_phones   # triggered by that event; its traces count them

# HA -> screen actions
ack_request()  { "$HA" call "${ACT}_acknowledge_request" >/dev/null; }   # our answer to their Ask tap
ask_bring_in() { "$HA" call "${ACT}_ask_bring_in" >/dev/null; }          # ignored while the dogs are inside

# Put the request to us back to none without a tap: an inside status clears it (a tick later).
clear_request_to_us() {
  "$HA" select "$OVR" inside >/dev/null 2>&1
  local i=0; while [ $i -lt 8 ]; do
    [ "$("$HA" get "$REQ_TO_US" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])' 2>/dev/null)" = none ] && break
    sleep 1; i=$((i + 1)); done
  "$HA" select "$OVR" none >/dev/null 2>&1
}

# The dogs and our open request are the screen's own: only taps change them (Letting out, Back
# in, On it). These helpers ask you for the tap when the state is not what a check needs.
# They use state, pause and wait_state from the calling script.
ensure_inside() {   # Back in clears the dogs and our request together
  if [ "$(state "$DOGS")" != inside ] || [ "$(state "$OUR_REQ")" != none ]; then
    pause "Tap the Your-dogs tile ONCE ('Back in') to put the dogs inside"
    wait_state "$DOGS" inside 10; wait_state "$OUR_REQ" none 10
  fi
}
ensure_out() {      # out or possibly out both count (Ask and the request alert accept either)
  if [ "$(state "$DOGS")" = inside ]; then
    pause "Tap the Your-dogs tile ONCE ('Letting out')"
    wait_state "$DOGS" out 10
  fi
}
