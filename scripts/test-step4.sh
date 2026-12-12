#!/usr/bin/env bash
# Step 4 walkthrough: request states in both directions on the test device, end to end with HA.
#   scripts/test-step4.sh
# You tap and look at the screen; this script drives the HA override and the screen's two API
# actions, asks HA (scripts/ha) what the screen published, and counts the traces of the
# request-event automation. Needs the bench device (names in scripts/lib/bench.sh).
# While it runs, the override timer is set to 10 min so "out"/"inside" overrides outlast the
# request timers, and the screen's Back in time to 10 min; the old values are restored at the end.
# Their request is "Ask" (screen -> HA, event esphome.dogs_test_request); ours is "Bring yours in?"
# (HA action ask_bring_in -> On it on the screen, local).
set -uo pipefail
HA="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ha"
. "$(dirname "$HA")/lib/bench.sh"
OVR_MIN=input_number.dogs_test_override_minutes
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
  clear_request_to_us
  ensure_inside
}
cleanup() {
  "$HA" select "$OVR" none >/dev/null 2>&1
  [ -n "${OLD_OVR_MIN:-}" ] && "$HA" set "$OVR_MIN" "$OLD_OVR_MIN" >/dev/null 2>&1
  [ -n "${OLD_BACK_IN_MIN:-}" ] && "$HA" set "$BACK_IN_MIN" "$OLD_BACK_IN_MIN" >/dev/null 2>&1
  clear_request_to_us
  echo; echo "reset: override none, request to us cleared, override minutes ${OLD_OVR_MIN:-?}, back in ${OLD_BACK_IN_MIN:-?} min"
  [ "$(state "$DOGS")" = inside ] || echo "The dogs are still $(state "$DOGS"): tap Back in on the screen."
}

"$HA" get "$DOGS" >/dev/null || { echo "cannot reach HA or the bench entities (check .env, BENCH in scripts/lib/bench.sh)"; exit 1; }
OLD_OVR_MIN=$(state "$OVR_MIN")
OLD_BACK_IN_MIN=$(state "$BACK_IN_MIN" | cut -d. -f1)
trap cleanup EXIT
"$HA" set "$OVR_MIN" 10 >/dev/null
"$HA" set "$BACK_IN_MIN" 10 >/dev/null
reset
echo "their request timer: $(state "$REQUEST_MIN") min, ours: $(state "$OUR_REQUEST_MIN") min (expected 2)"

say "1. Override out, tap Ask"
"$HA" select "$OVR" out >/dev/null; sleep 2
M=$(last_trace)
pause "Tap the Ask tile ONCE"
wait_state "$REQ_TO_US" sent
expect_traces "$M" 1 "ask tap"
check_screen "Left tile 'Asked · waiting' (yellow on dark), footer 'Request sent at $(changed_at "$REQ_TO_US") · waiting for next door'?"

say "2. Next door acknowledges (HA action ${ACT}_acknowledge_request)"
ack_request
wait_state "$REQ_TO_US" acknowledged 10
check_screen "Left tile 'Asked · they're on it' (green), subtitle 'Next door got your request and is bringing their dogs in.', footer 'Next door replied at $(changed_at "$REQ_TO_US")'?"

say "3. Override inside: the screen clears the request"
"$HA" select "$OVR" inside >/dev/null
wait_state "$REQ_TO_US" none
check_screen "Card shows 'Neighbor’s Dogs are' / 'Inside', left tile 'No need to ask' (dimmed), normal footer?"

say "4. Your dogs out, next door asks us to bring them in"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$DOGS" out
ask_bring_in; wait_state "$OUR_REQ" asked 10
check_screen "Blue card 'Bring yours in?' / 'Next door asked at $(changed_at "$OUR_REQ"). They want to let their dogs out.', blue 'On it' tile, Your-dogs still 'Back in' with countdown, footer 'Tap On it now, then Back in once yours are inside'?"

say "5. Tap On it (local: no HA event)"
M=$(last_trace)
pause "Tap the On it tile ONCE"
wait_state "$OUR_REQ" acknowledged
expect_traces "$M" 0 "on it tap (nothing sent to HA)"
check_screen "Card back to 'Inside', left tile 'No need to ask', footer 'You told next door you're bringing yours in'?"

say "6. Tap Back in"
pause "Tap the Your-dogs tile ONCE ('Back in')"
wait_state "$DOGS" inside
wait_state "$OUR_REQ" none
check_screen "Your-dogs tile 'Letting out', footer 'Next door sees when your dogs are out'?"

say "6b. Back in without On it clears the request too"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$DOGS" out
ask_bring_in; wait_state "$OUR_REQ" asked 10
check_screen "Blue 'Bring yours in?' card and 'On it' tile?"
M=$(last_trace)
pause "Tap the Your-dogs tile ONCE ('Back in'), NOT On it"
wait_state "$DOGS" inside
wait_state "$OUR_REQ" none
expect_traces "$M" 0 "back in with an open request (local)"
check_screen "Card normal, Your-dogs 'Letting out', default footer?"

say "7. Ask again, then let our request expire (our_request_minutes)"
pause "Tap the Your-dogs tile ONCE ('Letting out')"
wait_state "$DOGS" out
ask_bring_in; wait_state "$OUR_REQ" asked 10
check_screen "Blue 'Bring yours in?' card and 'On it' tile again?"
echo "   waiting for the screen to expire it after $(state "$OUR_REQUEST_MIN") min (up to 135 s); do not tap"
wait_state "$OUR_REQ" none 135
sleep 1
check_screen "Card and left tile back to normal (inside / 'No need to ask'), Your-dogs still 'Back in' with its countdown, default footer?"
pause "Tap the Your-dogs tile ONCE ('Back in')"
wait_state "$DOGS" inside

say "8. Their request expires by itself"
"$HA" select "$OVR" out >/dev/null; sleep 2
pause "Tap the Ask tile ONCE"
wait_state "$REQ_TO_US" sent
echo "   waiting for the screen to expire it after $(state "$REQUEST_MIN") min (up to 135 s); do not tap"
wait_state "$REQ_TO_US" none 135
sleep 1
check_screen "Left tile back to 'Ask them to bring dogs in' (orange), default footer?"

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
