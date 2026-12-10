#!/usr/bin/env bash
# Step 4 walkthrough: request states in both directions on the test device, end to end with HA.
#   scripts/test-step4.sh
# You tap and look at the screen; this script drives the test helpers, asks HA (scripts/ha) what
# happened and counts the automation traces. Needs the test device (dogs_test_*).
# While it runs, the override timer is set to 10 min so "out"/"inside" overrides outlast the
# 2-minute request timers; the old value is restored at the end.
set -uo pipefail
HA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ha"
SW=input_boolean.dogs_test_neighbor_out
REQ=input_select.dogs_test_neighbor_request
OUR=input_select.dogs_test_our_request
OVR=input_select.dogs_test_override
OVR_MIN=input_number.dogs_test_override_minutes
REQ_MIN=input_number.dogs_test_neighbor_request_minutes
AUTO=automation.dogs_test_neighbor_events
FAILS=0

state() { "$HA" get "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])'; }
# last_changed of an entity as the screen formats it (local time, e.g. 8:24 PM)
changed_at() {
  "$HA" get "$1" | python3 -c '
import json, sys, datetime
t = datetime.datetime.fromisoformat(json.load(sys.stdin)["last_changed"]).astimezone()
print(t.strftime("%I:%M %p").lstrip("0"))'
}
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
traces() { "$HA" traces "$AUTO" "${1:-5}"; }
last_trace() { traces 1 | cut -d' ' -f1; }
traces_after() { traces 5 | awk -v m="$1" '$1 > m' | wc -l | tr -d ' '; }
expect_traces() { # marker expected label
  sleep 2
  local n; n=$(traces_after "$1")
  if [ "$n" = "$2" ]; then pass "$3: $n new HA trace(s)"; else fail "$3: $n new HA trace(s), wanted $2"; fi
}

reset() {
  "$HA" select "$OVR" none >/dev/null 2>&1
  "$HA" off "$SW" >/dev/null 2>&1
  "$HA" select "$REQ" none >/dev/null 2>&1
  "$HA" select "$OUR" none >/dev/null 2>&1
}
cleanup() {
  reset
  [ -n "${OLD_OVR_MIN:-}" ] && "$HA" set "$OVR_MIN" "$OLD_OVR_MIN" >/dev/null 2>&1
  echo; echo "reset: override none, neighbor_out off, both requests none, override minutes ${OLD_OVR_MIN:-?}"
}

"$HA" get "$SW" >/dev/null || { echo "cannot reach HA (check .env)"; exit 1; }
OLD_OVR_MIN=$(state "$OVR_MIN")
trap cleanup EXIT
"$HA" set "$OVR_MIN" 10 >/dev/null
reset
echo "neighbor request timer: $(state "$REQ_MIN") min (expected 2)"

say "1. Override out, tap Ask"
"$HA" select "$OVR" out >/dev/null; sleep 2
M=$(last_trace)
pause "Tap the Ask tile ONCE"
wait_state "$REQ" sent
expect_traces "$M" 1 "ask tap"
check_screen "Left tile 'Asked · waiting' (yellow on dark), footer 'Request sent at $(changed_at "$REQ") · waiting for next door'?"

say "2. Next door acknowledges"
"$HA" select "$REQ" acknowledged >/dev/null; sleep 2
check_screen "Left tile 'Asked · they're on it' (green), subtitle 'Next door got your request and is bringing their dogs in.', footer 'Next door replied at $(changed_at "$REQ")'?"

say "3. Override inside: HA clears the request"
"$HA" select "$OVR" inside >/dev/null
wait_state "$REQ" none
check_screen "Card shows "Neighbor’s Dogs are" / 'Inside', left tile 'No need to ask' (dimmed), normal footer?"

say "4. Your dogs out, next door asks us to bring them in"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$SW" on
"$HA" select "$OUR" asked >/dev/null; sleep 2
check_screen "Blue card 'Bring yours in?' / 'Next door asked at $(changed_at "$OUR"). They want to let their dogs out.', blue 'On it' tile, Your-dogs still 'Back in' with countdown, footer 'Tap On it now, then Back in once yours are inside'?"

say "5. Tap On it"
M=$(last_trace)
pause "Tap the On it tile ONCE"
wait_state "$OUR" acknowledged
expect_traces "$M" 1 "on it tap"
if traces 1 | grep -q 'event_type=esphome\.dogs_test_ack.*"source": "screen"'; then pass "ack event has source: screen"
else fail "last trace is not esphome.dogs_test_ack with source: screen"; traces 1 | sed 's/^/   /'; fi
check_screen "Card back to 'Inside', left tile 'No need to ask', footer 'You told next door you're bringing yours in'?"

say "6. Tap Back in"
pause "Tap the Your-dogs tile ONCE ('Back in')"
wait_state "$SW" off
wait_state "$OUR" none
check_screen "Your-dogs tile 'Letting out', footer 'Next door sees when your dogs are out'?"

say "6b. Back in without On it also acknowledges"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$SW" on
"$HA" select "$OUR" asked >/dev/null; sleep 2
check_screen "Blue 'Bring yours in?' card and 'On it' tile?"
M=$(last_trace)
pause "Tap the Your-dogs tile ONCE ('Back in'), NOT On it"
wait_state "$SW" off
wait_state "$OUR" none
expect_traces "$M" 2 "back in with an open request (ack + dogs_in)"
EV=$(traces 2 | grep -o 'event_type=esphome\.dogs_test_[a-z_]*' | sed 's/.*dogs_test_//' | tr '\n' ' ')
[ "$EV" = "ack dogs_in " ] && pass "events in order: ack, dogs_in" || fail "events were '$EV', wanted 'ack dogs_in'"
check_screen "Card normal, Your-dogs 'Letting out', default footer?"

say "7. Ask again, then let the 2-minute timer run out"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$SW" on
"$HA" select "$OUR" asked >/dev/null; sleep 2
check_screen "Blue 'Bring yours in?' card and 'On it' tile again?"
echo "   waiting for HA's timer (up to 135 s); do not tap"
wait_state "$SW" off 135
wait_state "$OUR" none 10
sleep 1
check_screen "Card and left tile back to normal (inside / 'No need to ask'), Your-dogs 'Letting out', default footer?"

say "8. Their request expires by itself"
"$HA" select "$OVR" out >/dev/null; sleep 2
pause "Tap the Ask tile ONCE"
wait_state "$REQ" sent
echo "   waiting for HA to expire the request after $(state "$REQ_MIN") min (up to 135 s); do not tap"
wait_state "$REQ" none 135
sleep 1
check_screen "Left tile back to 'Ask them to bring dogs in' (orange), default footer?"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
