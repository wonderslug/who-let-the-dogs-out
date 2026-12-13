#!/usr/bin/env bash
# Audio step walkthrough: the request chime through the Waveshare 4B's speaker.
#   scripts/test-step-audio.sh
# You listen and tap; this script reads the device log (esphome logs, in the background), drives the
# screen's ask_bring_in action through HA (scripts/ha) and checks the chime log lines:
#   "chime"                                   each chime (pulse; the step 5 count)
#   "[chime]: sound <name>, volume V -> D dB"  the sound started at that level
#   "chime: still playing, sound skipped"      a chime during a sound: pulse only
#   "chime: volume 0, silent"                  Volume 0: pulse only
#   "chime: sound ended" / "chime: amp off"    end of the sound, amp off 300 ms later
# Needs the Waveshare bench device (wltdo-test-bench, entity names in scripts/lib/bench.sh), flashed
# with the default build (chime_sound knock). Check 7 reflashes it with knock_soft and back (OTA).
# While it runs, the screen's Back in time is 10 min and our request time 5 min; both are restored.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-wltdo-test-bench-waveshare}
HOST=${HOST:-10.8.10.3}   # through the tunnel; HOST=wltdo-test-bench.local for a WG=0 bench build
ESPHOME="$ROOT/.venv/bin/esphome"
LOG=$(mktemp -t dogs-audio-log)
. "$ROOT/scripts/lib/bench.sh"
FAILS=0

state() { "$HA" get "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])'; }
say()   { printf '\n== %s\n' "$*"; }
pass()  { printf '   PASS  %s\n' "$*"; }
fail()  { printf '   FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }
ask()   { local a; read -r -p "   $1 [y/n] " a; [ "$a" = y ]; }
pause() { read -r -p "   $1 (Enter) " _; }
check_ear() { if ask "$1"; then pass "heard: $1"; else fail "heard: $1"; fi; }
wait_state() { # entity wanted [seconds]
  local t=${3:-15} i=0 s
  while [ $i -lt $t ]; do s=$(state "$1"); [ "$s" = "$2" ] && { pass "$1 = $2"; return 0; }; sleep 1; i=$((i + 1)); done
  fail "$1 is '$s', wanted '$2'"; return 1
}

# --- device log ---------------------------------------------------------------
LOGPID=
start_log() {
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  "$ESPHOME" logs --device "$HOST" "$ROOT/devices/$DEVICE.yaml" >>"$LOG" 2>&1 &
  LOGPID=$!
  sleep 8
}
mark()  { wc -l <"$LOG" | tr -d ' '; }
since() { tail -n +"$(($1 + 1))" "$LOG" | sed 's/\x1b\[[0-9;]*m//g'; }
count() { since "$1" | grep -cE "$2"; }      # mark regex
expect_count() { # mark regex wanted label
  local n; n=$(count "$1" "$2")
  if [ "$n" = "$3" ]; then pass "$4: $n"; else fail "$4: $n, wanted $3"; fi
}
CHIME='\]: chime$'
SOUND='\]: sound [a-z_]+, volume'
expect_gap() { # mark seconds label: chimes since mark are seconds +-2 apart
  local gaps
  gaps=$(since "$1" | grep -E "$CHIME" | sed -E 's/^\[([0-9:.]+)\].*/\1/' | python3 -c '
import sys
t = [sum(float(x) * m for x, m in zip(l.strip().split(":"), (3600, 60, 1))) for l in sys.stdin if l.strip()]
print(" ".join("%.1f" % (b - a) for a, b in zip(t, t[1:])))')
  if [ -n "$gaps" ] && python3 -c "import sys; g=[float(x) for x in '$gaps'.split()]; sys.exit(0 if all(abs(x-$2)<=2 for x in g) else 1)"; then
    pass "$3: chimes ${gaps}s apart"
  else fail "$3: gaps '${gaps}', wanted ${2}s"; fi
}
expect_db() { # mark volume wanted_db: the last sound line since mark plays at that level (+-0.1)
  local line db
  line=$(since "$1" | grep -E "$SOUND" | tail -1)
  db=$(printf '%s' "$line" | sed -nE 's/.*-> (-?[0-9.]+) dB.*/\1/p')
  if [ -n "$db" ] && python3 -c "import sys; sys.exit(0 if abs($db - ($3)) <= 0.1 else 1)"; then
    pass "volume $2 -> $db dB"
  else fail "volume $2: '${line:-no sound line}', wanted $3 dB"; fi
}
expect_amp_off() { # mark: each sound ended is followed by amp off
  local e o; e=$(count "$1" 'chime: sound ended'); o=$(count "$1" 'chime: amp off')
  if [ "$e" -gt 0 ] && [ "$e" = "$o" ]; then pass "amp off after each sound ($o)"; else fail "sound ended $e, amp off $o"; fi
}

cleanup() {
  [ -n "${OLD_OUT_MIN:-}" ] && "$HA" set "$BACK_IN_MIN" "$OLD_OUT_MIN" >/dev/null 2>&1
  [ -n "${OLD_OUR_MIN:-}" ] && "$HA" set "$OUR_REQUEST_MIN" "$OLD_OUR_MIN" >/dev/null 2>&1
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "reset: back in ${OLD_OUT_MIN:-?} min, our request ${OLD_OUR_MIN:-?} min; device log: $LOG"
  [ "$(state "$DOGS")" = inside ] || echo "The dogs are still $(state "$DOGS"): tap Back in on the screen."
}
# Your dogs out (tap) and next door asks (HA action), from a clean request.
out_and_ask() {
  if [ "$(state "$OUR_REQ")" != none ]; then ensure_inside; fi
  ensure_out
  M=$(mark); T0=$(date +%s)
  ask_bring_in
  wait_state "$OUR_REQ" asked 10
  sleep 3
}
since_ask() { local left=$(( T0 + $1 - $(date +%s) )); [ $left -gt 0 ] && sleep $left; return 0; }
test_chime() { # volume label: set the slider, tap Test the chime, check the level
  pause "Settings > Alerts: Volume $1, then tap 'Test the chime' ONCE"
}

"$HA" get "$DOGS" >/dev/null || { echo "cannot reach HA or the bench entities (check .env, BENCH in scripts/lib/bench.sh)"; exit 1; }
OLD_OUT_MIN=$(state "$BACK_IN_MIN" | cut -d. -f1)
OLD_OUR_MIN=$(state "$OUR_REQUEST_MIN" | cut -d. -f1)
trap cleanup EXIT
"$HA" set "$BACK_IN_MIN" 10 >/dev/null
"$HA" set "$OUR_REQUEST_MIN" 5 >/dev/null
ensure_inside
start_log
[ -s "$LOG" ] || echo "   (device log is empty so far: $LOG; check 'make logs DEVICE=$DEVICE')"

say "0. Defaults"
echo "   Settings: Alerts > Request chime on, Repeat every 30 s; Night > Chime at night off;"
echo "   debug page (long-press the clock) > Night: tap Day (night_active no). Stay in Settings."
pause "Done?"

say "1. Test the chime: one clean knock"
M=$(mark)
pause "Settings > Alerts: Volume 100, then tap 'Test the chime' ONCE and listen closely (also for 5 s after)"
sleep 4
expect_count "$M" "$SOUND" 1 "sounds"
expect_count "$M" "$CHIME" 1 "chimes"
expect_amp_off "$M"
check_ear "Exactly one knock, no click or pop at the start or the end, no hiss after it?"

say "2. Volume steps 100 / 50 / 20 / 0"
for v in 100 50 20; do
  M=$(mark); test_chime "$v"; sleep 3
  case $v in 100) want=0 ;; 50) want=-10 ;; 20) want=-23.2 ;; esac
  expect_db "$M" "$v" "$want"
done
check_ear "A clear, even step down from 100 to 50 to 20 (50 about half as loud as 100)?"
M=$(mark); test_chime 0; sleep 3
expect_count "$M" "$SOUND" 0 "sounds at volume 0"
expect_count "$M" 'chime: volume 0, silent' 1 "silent chime at volume 0"
check_ear "Silence at 0 (the overlay still flashed over Settings)?"
pause "Set Volume back to 70, then Back to the main screen"

say "3. Alert every 30 s: sound and pulse together"
out_and_ask
echo "   listen and watch for 65 s"
since_ask 65
nc=$(count "$M" "$CHIME"); ns=$(count "$M" "$SOUND")
[ "$nc" = 3 ] && pass "3 chimes in 65 s" || fail "$nc chimes in 65 s, wanted 3"
[ "$ns" = 3 ] && pass "3 sounds in 65 s" || fail "$ns sounds in 65 s, wanted 3"
expect_gap "$M" 30 "30 s interval"
check_ear "Each knock came with the card pulse, every 30 s?"

say "4. On it partway through"
pause "Wait for the next knock, then tap On it right away"
M=$(mark)
wait_state "$OUR_REQ" acknowledged
echo "   watching for 35 s"; sleep 35
expect_count "$M" "$CHIME" 0 "chimes after On it"
expect_count "$M" "$SOUND" 0 "sounds after On it"
check_ear "No more knocks after On it (one already playing may have finished)?"

say "5. Once"
pause "Settings > Alerts: Repeat every Once (tap + until it stops), then Back"
out_and_ask
echo "   watching for 40 s"; since_ask 40
expect_count "$M" "$CHIME" 1 "chimes with once"
expect_count "$M" "$SOUND" 1 "sounds with once"
pause "Tap the Your-dogs tile ONCE ('Back in') to clear the request"
wait_state "$OUR_REQ" none 10

say "6. Night mode"
pause "Settings > Night: Chime at night off; debug page > Night: tap Night (night_active YES); then back to the main screen and let it dim"
out_and_ask
since_ask 10
expect_count "$M" "$SOUND" 0 "sounds at night, night chime off"
check_ear "No sound, but the screen woke and shows the blue card?"
M=$(mark)
pause "Settings > Night: Chime at night on, then Back"
sleep 4
expect_count "$M" "$SOUND" 1 "sounds after Chime at night on"
check_ear "It knocked once?"
pause "Tap the Your-dogs tile ONCE ('Back in'); debug page > Night: tap Reset; Settings: Repeat every 30 s, Chime at night off"
wait_state "$OUR_REQ" none 10

say "7. Rebuild with chime_sound knock_soft"
if ask "Flash the knock_soft build over the air now (about 3 min)?"; then
  kill "$LOGPID" 2>/dev/null; LOGPID=
  "$ESPHOME" -s chime_sound knock_soft run --no-logs --device "$HOST" "$ROOT/devices/$DEVICE.yaml" || fail "knock_soft build/OTA"
  sleep 20; start_log
  M=$(mark)
  pause "Settings > Alerts: tap 'Test the chime' ONCE"
  sleep 4
  n=$(since "$M" | grep -cE '\]: sound knock_soft, volume')
  [ "$n" = 1 ] && pass "plays knock_soft" || fail "knock_soft sound lines: $n"
  check_ear "The softer knock, otherwise the same (pulse, volume)?"
  if ask "Flash the default build (knock) back now?"; then
    kill "$LOGPID" 2>/dev/null; LOGPID=
    "$ESPHOME" run --no-logs --device "$HOST" "$ROOT/devices/$DEVICE.yaml" || fail "default build/OTA"
    sleep 20; start_log
  else echo "   remember: make ota DEVICE=$DEVICE puts the default sound back"; fi
else fail "check 7 skipped"; fi

say "8. After 10 minutes idle"
ensure_inside
echo "   leave the screen alone for 10 minutes (it dims; nothing chimes)"
for i in 10 9 8 7 6 5 4 3 2 1; do printf '   %d min left\r' "$i"; sleep 60; done; echo
out_and_ask
since_ask 5
expect_count "$M" "$SOUND" 1 "first sound after 10 min idle"
check_ear "It knocked at once, at normal loudness, with no pop?"
pause "Tap On it, then Back in"

say "9. The Guition still builds"
echo "   (both test devices are named wltdo-test-bench, so this reuses the same build folder)"
if (cd "$ROOT" && make build DEVICE=wltdo-test-bench-guition >/dev/null 2>&1); then pass "make build DEVICE=wltdo-test-bench-guition"
else fail "make build DEVICE=wltdo-test-bench-guition"; fi
echo "   Its behaviour: flash it in place of the Waveshare and run scripts/test-step5.sh."

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
