#!/usr/bin/env bash
# Step 9 walkthrough: Wi-Fi setup (setup screen, scan list, password keyboard, hotspot +
# captive portal, Forget, fallback hotspot, live build has no credentials).
#   scripts/test-step9.sh [PORT=/dev/cu.wchusbserial...]
# The test device must be built with wifi_preset: "none" (the default in
# devices/wltdo-test-bench-guition.yaml), i.e. no network in the YAML, exactly like live.
# The device moves between "no network" and your network, so its log is read over USB
# (esphome logs --device $PORT, in the background): keep the USB cable plugged in.
# You tap and look; the script times things from the log ("wifi_setup" lines, the wifi
# component's "Setting up AP" / "Starting fallback AP" / "Connected", offline_reason).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HA="$ROOT/scripts/ha"
DEVICE=${DEVICE:-wltdo-test-bench-guition}
PORT=${PORT:-$(ls /dev/cu.wchusbserial* /dev/cu.usbserial* /dev/cu.usbmodem* 2>/dev/null | head -1)}
AP=WLTDO-Setup-Test
LOG=$(mktemp -t dogs-step9-log)
FAILS=0
SKIPS=0

say()   { printf '\n== %s\n' "$*"; }
pass()  { printf '   PASS  %s\n' "$*"; }
fail()  { printf '   FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }
skip()  { printf '   SKIP  %s\n' "$*"; SKIPS=$((SKIPS + 1)); }
ask()   { local a; read -r -p "   $1 [y/n] " a; [ "$a" = y ]; }
pause() { read -r -p "   $1 (Enter) " _; }
check_screen() { if ask "$1"; then pass "screen: $1"; else fail "screen: $1"; fi; }

# --- device log (USB) -----------------------------------------------------------
LOGPID=
start_log() {
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  "$ROOT/.venv/bin/esphome" logs --device "$PORT" "$ROOT/devices/$DEVICE.yaml" >>"$LOG" 2>&1 &
  LOGPID=$!
  sleep 6
}
mark() { wc -l <"$LOG" | tr -d ' '; }
since() { tail -n +"$(($1 + 1))" "$LOG" | sed 's/\x1b\[[0-9;]*m//g'; }
wait_log() { # mark regex seconds -> 0 if seen
  local i=0
  while [ $i -lt "$3" ]; do since "$1" | grep -qE -e "$2" && return 0; sleep 1; i=$((i + 1)); done
  return 1
}
expect_log() { # mark regex seconds label
  if wait_log "$1" "$2" "$3"; then pass "$4"; else fail "$4 (no '$2' in the log)"; fi
}
expect_no_log() { # mark regex label
  if since "$1" | grep -qE -e "$2"; then fail "$3 (log: $(since "$1" | grep -E -e "$2" | head -1))"; else pass "$3"; fi
}

cleanup() {
  [ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null
  echo; echo "device log: $LOG"
  echo "The test device keeps whatever network it has saved now (Settings > Wi-Fi > Forget clears it)."
}
trap cleanup EXIT

[ -n "$PORT" ] || { echo "No USB serial port found; plug the Guition in or pass PORT=/dev/cu.*"; exit 1; }
grep -qE '^\s*wifi_preset: "none"' "$ROOT/devices/$DEVICE.yaml" \
  || { echo "devices/$DEVICE.yaml must have wifi_preset: \"none\" for this test"; exit 1; }
echo "Device: $DEVICE on $PORT, hotspot $AP"

say "1. Flash over USB: setup screen and the $AP hotspot"
if ask "Erase the flash first, so this is a true first boot (clears saved settings too)?"; then
  "$ROOT/.venv/bin/python" -m esptool --port "$PORT" erase_flash || fail "erase_flash"
fi
( cd "$ROOT" && make flash DEVICE="$DEVICE" PORT="$PORT" ) || { fail "make flash"; exit 1; }
M=$(mark)
start_log
# Boot lines can pass before the USB log attaches; the screen / phone questions below decide then.
wait_log "$M" "AP SSID: '$AP'" 20 && pass "hotspot $AP set up (log)" || echo "   (boot log missed: checked on the phone below)"
wait_log "$M" 'no network saved: setup screen' 5 && pass "setup screen (log)" || echo "   (boot log missed: checked on the screen below)"
expect_no_log "$M" 'offline_reason none -> wifi' "no offline screen without a saved network"
check_screen "'Let's get connected' with WLTDO-Setup-Test in step 1, as in docs/mockups/setup.png?"
check_screen "Your phone lists the Wi-Fi '$AP' (open, no password)?"
pause "Do not join it yet."

say "2. On-screen path: scan list, wrong password"
M=$(mark)
pause "Tap 'Set up Wi-Fi on this screen'"
expect_log "$M" 'scan: [0-9]+ networks' 20 "scan finished"
check_screen "Choose Wi-Fi lists your networks: bars, locks and order match your phone's 2.4 GHz view (strongest first, no hidden entries, no duplicates)?"
M=$(mark)
pause "Tap Scan twice quickly: only one scan may run (the second tap is within 10 s)"
sleep 3
n=$(since "$M" | grep -cE 'scan: [0-9]+ networks')
[ "$n" -le 1 ] && pass "at most one scan in 10 s ($n)" || fail "$n scans within 10 s"
pause "Tap your network (with the lock). Type a WRONG password (8+ characters), try Show/Hide, Shift (next letter only) and 123"
M=$(mark)
pause "Tap Connect now"
check_screen "Button reads 'Connecting…' with a spinner, keyboard dimmed and not typing?"
echo "   (with no network saved before, the failure takes up to ~60 s: 30 s for the new network,"
echo "    30 s for wifi.configure's fallback to the previous (empty) one)"
expect_log "$M" "connect: '.*' FAILED" 80 "wrong password reported as a failure"
expect_log "$M" 'back to setup mode' 5 "no network saved after the failure"
check_screen "'Couldn't connect. Check the password.' under the field, typed text still there, keys work again?"

say "3. Correct password: connects, main screen, HA"
pause "Fix the password (Clear, or Del), then tap Connect"
M=$(mark)
expect_log "$M" "connect: '.*' connected" 45 "connected"
expect_log "$M" "saved '" 5 "network written to flash"
expect_log "$M" 'HA connected: API reboot timeout 15 min' 60 "Home Assistant connected"
check_screen "Main screen with the current dog status (not 'Checking…' / 'No connection')?"
pause "Long-press the clock > Network"
check_screen "Debug network page: Wi-Fi up, Next door (HA API) up, offline_reason 0 (none)? Then Back"
STATUS=$("$HA" get sensor.dogs_test_neighbor_status 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])' 2>/dev/null)
[ -n "$STATUS" ] && pass "HA answers (neighbor_status = $STATUS)" || fail "HA did not answer (check .env)"

say "4. Reboot: reconnects to the saved network, no setup screen"
pause "Unplug the screen, wait 5 s, plug it back in, then press Enter"
M=$(mark)
start_log
expect_log "$M" 'HA connected: API reboot timeout' 90 "reconnected to the saved network and HA after the reboot"
expect_no_log "$M" 'no network saved: setup screen' "setup screen not shown"
check_screen "Main screen after the reboot?"

say "5. Settings > Wi-Fi > Forget"
pause "Open Settings (sliders) > Wi-Fi, tap Forget"
check_screen "Dialog 'Forget <your network>?' with Cancel and Forget?"
M=$(mark)
pause "Tap Cancel"
sleep 2
expect_no_log "$M" 'forget:' "Cancel does nothing"
check_screen "Back on Settings > Wi-Fi, still connected?"
M=$(mark)
pause "Tap Forget again, then Forget in the dialog"
expect_log "$M" 'forget: clearing the saved network' 10 "forget ran"
expect_log "$M" "AP SSID: '$AP'" 20 "hotspot set up again"
check_screen "Setup screen, and the phone sees '$AP' again?"

say "6. Phone path: captive portal"
M=$(mark)
echo "   On the phone: join '$AP'. A setup page should open by itself (else browse to 192.168.4.1)."
echo "   Pick your network, enter the password, Save. Leave the screen alone."
expect_log "$M" 'connected: leaving the setup screen' 180 "device connected and left the setup screen by itself"
check_screen "Main screen now, without touching it?"
pause "Note for the report: the portal page also shows an 'OTA Update' (firmware upload) form - see README"

say "7. Hidden network"
if ask "Do you have a hidden 2.4 GHz test SSID to use?"; then
  pause "Settings > Wi-Fi > Choose > 'Hidden network? Type its name': type the name, Next, the password, Connect"
  M=$(mark)
  expect_log "$M" "connect: '.*' connected" 75 "joined the hidden network"
  check_screen "Main screen, and Settings > Wi-Fi shows the hidden network's name?"
  pause "Settings > Wi-Fi > Choose your normal network again and connect to it (so step 8 uses it)"
else
  skip "no hidden SSID: hidden-network entry checked in the preview only (docs/screens/wifi-hidden*.png)"
fi

say "8. Saved network unreachable: offline screen, fallback hotspot, recovery"
M=$(mark)
pause "Turn the router (or its 2.4 GHz radio) OFF now, then press Enter"
expect_log "$M" 'offline_reason none -> wifi' 50 "offline (Wi-Fi) after the 30 s delay"
expect_no_log "$M" 'no network saved: setup screen' "not the setup screen"
check_screen "'No connection' / 'This screen isn't on your Wi-Fi.' (not the setup screen)?"
expect_log "$M" 'Starting fallback AP' 90 "fallback hotspot after ap_timeout (1 min)"
check_screen "Phone sees '$AP' again?"
M=$(mark)
pause "Turn the router back ON, then press Enter (do not touch the screen)"
expect_log "$M" 'offline_reason wifi -> none|offline_reason [a-z]+ -> none' 240 "reconnected by itself"
check_screen "Main screen back with the dog status, hotspot gone from the phone's list?"

say "9. Live build: no SSID or password compiled in, hotspot WLTDO-Setup"
( cd "$ROOT" && make build DEVICE=wltdo-live-guition >/tmp/dogs-step9-live.log 2>&1 ) \
  && pass "live build compiles" || fail "live build failed (/tmp/dogs-step9-live.log)"
"$ROOT/.venv/bin/python" - "$ROOT" "$(ls -td "$ROOT"/devices/.esphome/build/wltdo-live-*/ | head -1)" <<'EOF' && pass "no credentials in the live build; hotspot WLTDO-Setup" || fail "live build check (see above)"
import pathlib, re, sys, yaml
root = pathlib.Path(sys.argv[1])
sec = yaml.safe_load(open(root / "secrets.yaml"))
live = pathlib.Path(sys.argv[2])   # newest devices/.esphome/build/wltdo-live-*/
src = (live / "src/main.cpp").read_text()
binf = (live / "build/firmware.factory.bin").read_bytes()
bad = 0
for k in ("wifi_ssid", "wifi_password"):
    v = str(sec[k])
    if v in src or v.encode() in binf:
        print(f"   {k} found in the live build"); bad += 1
if "add_sta(" in src:
    print("   the live build configures a network (add_sta)"); bad += 1
aps = re.findall(r'set_ssid\("([^"]*)"', src)
if aps != ["WLTDO-Setup"]:
    print(f"   AP SSID(s) {aps}, wanted ['WLTDO-Setup']"); bad += 1
sys.exit(1 if bad else 0)
EOF

echo; [ $FAILS -eq 0 ] && echo "ALL CHECKS PASSED ($SKIPS skipped)" || echo "$FAILS check(s) FAILED ($SKIPS skipped)"
exit $FAILS
