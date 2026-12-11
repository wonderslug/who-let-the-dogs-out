#!/usr/bin/env bash
# Step 10 walkthrough: the WireGuard secure link (tunnel to pfSense), its offline case, the firewall
# probe, sntp-only boot, and the live build.
#   scripts/test-step10.sh            (all steps)
#   STEPS="3 4" scripts/test-step10.sh
# You move the device, tap and look; this script reads the device log to time things and asks HA
# (scripts/ha) for states. Keep the test screen USB-powered from this Mac if you can: the log then
# comes over USB and survives tunnel outages (PORT=/dev/cu.* to choose; PORT=none forces the
# tunnel). Without USB the log goes through the tunnel (10.8.10.3) and drops while it is down.
# Needs: the Guition test device flashed with has_wireguard "true", HA's ESPHome entry for
# wltdo-test-bench pointing at 10.8.10.3 (see README "Secure link"), secrets.yaml filled in.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-wltdo-test-bench-guition}
TUNNEL_IP=10.8.10.3
PORT=${PORT:-$(ls /dev/cu.usbserial* /dev/cu.wchusbserial* /dev/cu.usbmodem* 2>/dev/null | head -1)}
[ "$PORT" = none ] && PORT=
STEPS=${STEPS:-"1 2 3 4 5 6 7"}
LOG=$(mktemp -t dogs-step10-log)
SUMMARY=$(mktemp -t dogs-step10-summary)
. "$ROOT/scripts/lib/bench.sh"
FAILS=0

state() { "$HA" get "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])'; }
say()   { printf '\n== %s\n' "$*"; }
pass()  { printf '   PASS  %s\n' "$*"; }
fail()  { printf '   FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }
note()  { printf '   %s\n' "$*"; echo "$*" >>"$SUMMARY"; }
ask()   { local a; read -r -p "   $1 [y/n] " a; [ "$a" = y ]; }
pause() { read -r -p "   $1 (Enter) " _; }
check_screen() { if ask "$1"; then pass "screen: $1"; else fail "screen: $1"; fi; }
want() { case " $STEPS " in *" $1 "*) return 0;; esac; return 1; }
wait_state() { # entity wanted [seconds]
  local t=${3:-15} i=0 s
  while [ $i -lt $t ]; do s=$(state "$1"); [ "$s" = "$2" ] && { pass "$1 = $2"; return 0; }; sleep 1; i=$((i + 1)); done
  fail "$1 is '$s', wanted '$2'"; return 1
}

# --- device log -----------------------------------------------------------------
LOGPID=
start_log() { # [usb|tunnel]
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  local dev=${PORT:-$TUNNEL_IP}
  [ "${1:-}" = tunnel ] && dev=$TUNNEL_IP
  "$ROOT/.venv/bin/esphome" logs --device "$dev" "$ROOT/devices/$DEVICE.yaml" >>"$LOG" 2>&1 &
  LOGPID=$!
  echo "   (device log from $dev)"
  sleep 6
}
mark() { wc -l <"$LOG" | tr -d ' '; }
since() { tail -n +"$(($1 + 1))" "$LOG" | sed 's/\x1b\[[0-9;]*m//g'; }
secs() { sed -E 's/^\[([0-9:.]+)\].*/\1/' | python3 -c '
import sys
for l in sys.stdin:
    h, m, s = l.strip().split(":"); print(int(h) * 3600 + int(m) * 60 + float(s))'; }
wait_log() { # mark regex seconds -> prints the line's time (s)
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
expect_no_log() { if since "$1" | grep -qE "$2"; then fail "$3 (log has '$2')"; else pass "$3"; fi; }
now_s() { python3 -c 'import time; t=time.localtime(); print(t.tm_hour*3600+t.tm_min*60+t.tm_sec)'; }
api_open() { nc -z -G 2 "$TUNNEL_IP" 6053 >/dev/null 2>&1; }

cleanup() {
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "device log: $LOG"
  echo "summary: $SUMMARY"; cat "$SUMMARY"
  echo "Leave pfSense's peer enabled, the HA entry enabled, and the Night time offset at 0."
}
trap cleanup EXIT

"$HA" get "$DOGS" >/dev/null || { echo "cannot reach HA or the bench entities (check .env, BENCH in scripts/lib/bench.sh)"; exit 1; }

say "0. Preflight"
if "$ROOT/.venv/bin/python" "$ROOT/scripts/wg_handshake.py" test; then
  pass "pfSense answers the test peer's handshake from this Mac (keys, PSK, port)"
else
  fail "pfSense did not answer the test peer from this Mac (see scripts/wg_handshake.py)"
fi

if want 1; then
  say "1. Home Wi-Fi: tunnel up, HA through 10.8.10.3"
  echo "   The endpoint is the public DNS name even at home (inside the LAN it resolves to pfSense's"
  echo "   LAN address; the device's VLAN must be allowed to reach it on the WireGuard port)."
  if [ -n "$PORT" ] && ask "Flash the WireGuard test build over USB ($PORT) now?"; then
    (cd "$ROOT" && make flash DEVICE="$DEVICE" PORT="$PORT") >/dev/null 2>&1 && pass "flashed" || fail "make flash"
  fi
  M=$(mark); start_log
  [ -z "$PORT" ] && echo "   (no USB: the log only works once the tunnel is up)"
  echo "   waiting up to 2 min for the secure link"
  if t=$(wait_log "$M" "secure link up" 120); then
    pass "secure link up"
    since "$M" | grep -E "boot -> (secure link|Home Assistant)" | sed 's/^/   /'
  else
    fail "no secure link within 2 min on the home Wi-Fi"
    note "home Wi-Fi: tunnel did NOT come up (check the device VLAN's rules to pfSense's WireGuard port)"
  fi
  check_screen "Debug (long-press the clock) > Network > Tunnel: 'Peer online: yes', 'Secure link: up', last handshake under 2 min?"
  expect_log "$M" "Home Assistant .*connected" 90 "HA connected"
  check_screen "HA: Settings > Devices & services > ESPHome > Who Let The Dogs Out (Test) shows host 10.8.10.3 and the device online?"
  echo "   Steps 2-9 on this build: run scripts/test-step{3,4,5,6,7,8,9}.sh now (another terminal) if you"
  echo "   want them on the home Wi-Fi too; they log through $TUNNEL_IP by default."
  pause "Continue with the hotspot"
fi

if want 2; then
  say "2. Phone hotspot: reconnect, tunnel within ~60 s, HA, taps, ota and logs through the tunnel"
  pause "Turn on the phone hotspot. On the screen: Settings > Wi-Fi > Choose > the hotspot, type the password, Connect; press Enter the moment you tap Connect"
  T0=$(now_s)
  i=0; while [ $i -lt 180 ] && ! api_open; do sleep 1; i=$((i + 1)); done
  if api_open; then
    d=$(( $(now_s) - T0 )); pass "device answers on $TUNNEL_IP:6053 through the tunnel ${d} s after Connect"
    note "hotspot: Connect -> device reachable through the tunnel: ${d} s"
    [ $d -le 75 ] && pass "within ~60 s" || fail "took ${d} s (want ~60 s)"
  else
    fail "device not reachable through the tunnel 3 min after Connect"
  fi
  M=$(mark); start_log
  expect_log "$M" "secure link up|Home Assistant .*connected|Got state" 60 "device log streams"
  check_screen "Main screen normal (no offline card), Settings > Wi-Fi shows the hotspot and 'Link to next door: Connected'?"
  M=$(mark)
  old=$(state "$DOGS")
  pause "Tap the Your-dogs tile ONCE"
  [ "$old" = inside ] && wait_state "$DOGS" out || wait_state "$DOGS" inside
  echo "   HA -> device: calling the ask_bring_in action (needs the dogs out) and watching the screen"
  if [ "$(state "$DOGS")" != inside ]; then
    ask_bring_in
    expect_log "$M" "ask_bring_in: asked" 15 "HA action reached the device"
  else
    echo "   (dogs are inside: ask_bring_in would be ignored; skipped)"
  fi
  pause "Tap the Your-dogs tile again to put it back (Enter when done)"
  say "2b. make ota / make logs through the tunnel"
  if (cd "$ROOT" && make ota DEVICE="$DEVICE" PORT= 2>&1 | tail -3 | grep -q "Successfully"); then
    pass "make ota went through $TUNNEL_IP"
  else
    fail "make ota through the tunnel"
  fi
  i=0; while [ $i -lt 120 ] && ! api_open; do sleep 2; i=$((i + 2)); done
  out=$(cd "$ROOT" && (make logs DEVICE="$DEVICE" PORT= 2>&1 & p=$!; sleep 20; kill $p 2>/dev/null) | sed 's/\x1b\[[0-9;]*m//g')
  echo "$out" | grep -qE "Connecting to $TUNNEL_IP|\[[DIW]\]" && pass "make logs through $TUNNEL_IP" || fail "make logs through the tunnel"
  M=$(mark); start_log
fi

if want 3; then
  say "3. Firewall probe (through the tunnel)"
  M=$(mark)
  pause "Debug > Network > Tunnel > 'Probe network' (takes up to ~8 s); press Enter after tapping"
  if wait_log "$M" "probe.*done" 30 >/dev/null; then
    since "$M" | grep -E "\[probe" | sed -E 's/^.*\]: /   /' | tee -a "$SUMMARY"
    n=$(since "$M" | grep -E "\[probe.*->" | grep -vcE -- "-> blocked$")
    [ "$n" = 0 ] && pass "every target blocked" || fail "$n target(s) not plain 'blocked' (see above)"
  else
    fail "no probe results in the log"
  fi
  check_screen "The page shows the same four results?"
fi

if want 4; then
  say "4. Secure link down at our end (pfSense)"
  [ -z "$PORT" ] && echo "   (no USB log: timings come from the screen only)"
  pause "Note the Uptime on the Tunnel page. Then in pfSense disable the wltdo-test peer (or block the WireGuard port on WAN); press Enter right after"
  M=$(mark); T0=$(now_s)
  if t1=$(wait_log "$M" "secure link down" 90); then
    pass "secure link down detected"
    if t2=$(wait_log "$M" "offline_reason none -> tunnel" 60); then
      python3 -c "print('   detect %.0f s after the change, offline screen %.0f s after detection' % ($t1-$T0, $t2-$t1))" | tee -a "$SUMMARY"
      python3 -c "import sys; sys.exit(0 if 28 <= $t2-$t1 <= 33 else 1)" && pass "offline screen 30 s after the layer went down" || fail "offline delay not ~30 s"
    else fail "offline_reason never became tunnel"; fi
  else
    [ -n "$PORT" ] && fail "no 'secure link down' in the log within 90 s"
  fi
  check_screen "'Can't reach next door's network' screen: Wi-Fi green, Secure link orange, Next door grey; Settings > Wi-Fi 'Link to next door: No secure link'?"
  pause "Wait at least 3 more minutes with the peer disabled (Enter when done)"
  [ -n "$PORT" ] && expect_no_log "$M" "Rebooting|rebooting|ESP-ROM:|rst:0x" "no reboot (log)"
  check_screen "Tunnel page Uptime has kept counting (no reboot)?"
  M=$(mark)
  pause "Re-enable the peer in pfSense; press Enter right after"
  T0=$(now_s)
  if t=$(wait_log "$M" "offline_reason tunnel -> none" 120); then
    python3 -c "print('   recovered %.0f s after re-enabling' % ($t-$T0))" | tee -a "$SUMMARY"; pass "recovered by itself"
  elif [ -z "$PORT" ]; then
    start_log tunnel; check_screen "Normal screen again?"
  else fail "no recovery within 2 min"; fi
fi

if want 5; then
  say "5. Home Assistant down with the tunnel up"
  echo "   HA: Settings > Devices & services > ESPHome > Who Let The Dogs Out (Test) > ⋮ > Disable"
  M=$(mark)
  pause "Disabled? (Enter)"
  expect_log "$M" "offline_reason none -> ha" 60 "offline (ha) after the delay"
  expect_no_log "$M" "secure link down" "secure link stayed up"
  check_screen "'Next door's system isn't answering.': Wi-Fi green, Secure link green, Next door orange?"
  M=$(mark)
  pause "Re-enable the entry in HA (Enter)"
  expect_log "$M" "offline_reason ha -> none" 90 "recovered by itself"
fi

if want 6; then
  say "6. Reboot on the hotspot: sntp clock, tunnel, night mode before HA"
  echo "   HA: disable the Who Let The Dogs Out (Test) entry again, so the clock and night mode can only come from sntp."
  pause "Disabled? (Enter)"
  M=$(mark)
  pause "Unplug the screen's power (USB) for 5 s and plug it back in; press Enter when it is plugged in"
  start_log
  expect_log "$M" "sntp.*Synchronized time" 90 "clock synced from sntp"
  expect_log "$M" "night.*ready \\(time synced\\)" 90 "night mode ready from the synced time"
  expect_log "$M" "boot -> secure link up" 120 "secure link up after boot"
  since "$M" | grep -E "Synchronized time|ready \\(time synced\\)|boot -> " | sed -E 's/^\[([0-9:.]+)\].*\]: /   \1  /' | tee -a "$SUMMARY"
  expect_no_log "$M" "boot -> Home Assistant connected" "HA not connected yet (entry disabled)"
  check_screen "The clock on the main screen shows the right local time?"
  pause "Debug > Night: make it night (time offset into the night window); press Enter"
  check_screen "The screen dims to the night level (night mode works without HA)?"
  pause "Put the time offset back to 0, then re-enable the entry in HA (Enter)"
  M=$(mark)
  expect_log "$M" "boot -> Home Assistant connected|Home Assistant .*connected" 90 "HA connected"
  since "$M" | grep -E "boot -> Home Assistant" | sed -E 's/^\[([0-9:.]+)\].*\]: /   \1  /' | tee -a "$SUMMARY"
fi

if want 7; then
  say "7. Live build: live keys, 10.8.10.2, no probe"
  if (cd "$ROOT" && make build DEVICE=wltdo-live-1807pasadena-guition >/dev/null 2>&1); then
    pass "live build compiles"
    L="$ROOT/devices/.esphome/build/wltdo-live-1807pasadena/src/main.cpp"
    T="$ROOT/devices/.esphome/build/wltdo-test-bench/src/main.cpp"
    grep -q 'wg->set_address("10.8.10.2")' "$L" && pass "tunnel address 10.8.10.2" || fail "live tunnel address"
    n=$(grep -cE 'dogs_probe|wg_probe|probe_text|Probe network|dbgt_probe' "$L")
    [ "$n" = 0 ] && pass "no probe code in the live build" || fail "live build has $n probe reference(s)"
    ips=$(grep -A12 'wireguard_allowed_ips\[\] PROGMEM' "$L" | grep -c '\.ip = "')
    [ "$ips" = 2 ] && pass "live allows only ha_ip/32 and admin_ip/32" || fail "live allowed IPs: $ips entries"
    lk=$(grep 'wg->set_private_key' "$L" | md5); tk=$(grep 'wg->set_private_key' "$T" 2>/dev/null | md5)
    [ -n "$tk" ] && [ "$lk" != "$tk" ] && pass "live private key differs from the test key" || fail "live/test private keys (same, or no test build)"
    grep -q 'wg->set_reboot_timeout(0)' "$L" && pass "no reboot on a dead tunnel" || fail "live reboot_timeout"
  else
    fail "live build failed (make build DEVICE=wltdo-live-1807pasadena-guition)"
  fi
  "$ROOT/.venv/bin/python" "$ROOT/scripts/wg_handshake.py" live >/dev/null && pass "pfSense answers the live peer" || fail "pfSense does not answer the live peer"
fi

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED" || echo "$FAILS check(s) FAILED"
exit $FAILS
