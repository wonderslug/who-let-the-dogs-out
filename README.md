# Who Let The Dogs Out (WLTDO)

ESPHome touchscreen that shows the neighbor whether our dogs are outside.
One codebase, several boards, two environments (`live`, `test`).

## ESPHome version

**ESPHome 2026.11.0**, pinned in [requirements.txt](requirements.txt) (same pin as the espcontrol project).
It is installed into a local `.venv`; the ESPHome Builder is not used.

## Setup

    make setup                  # creates .venv, installs pinned ESPHome, links secrets
    cp secrets.example.yaml secrets.yaml && make keys   # then fill in secrets.yaml
    cp .env.example .env        # HA_URL / HA_TOKEN for scripts/ha

## Build, flash, logs

    make build DEVICE=wltdo-test-guition
    make flash DEVICE=wltdo-test-guition [PORT=/dev/cu.wchusbserial2110]   # USB, first time
    make ota   DEVICE=wltdo-test-guition [ADDR=192.168.x.y]   # network: through the tunnel by default
    make logs  DEVICE=wltdo-test-guition [ADDR=...]
    make build DEVICE=wltdo-test-guition WG=0   # no WireGuard (bench work on the LAN);
                                                # use WG=0 for flash/ota/logs too, with ADDR=wltdo-test.local
    make clean

## Desktop preview

    make preview    # SDL window on the Mac (brew install sdl2); keys 1/2/3/0 status, B your dogs
                    # out/in, R their request (ask, ack, clear), O our request (ask_bring_in, which
                    # starts the alert, then on it, clear),
                    # W/L/H simulate Wi-Fi/secure link/HA down (3 s delay), C chime interval,
                    # M chime on/off, T test chime, J night on/off (time offset), D dim now,
                    # S network saved on/off (off: setup screen), N scans find nothing;
                    # Wi-Fi is mocked: password "barkbark" connects, others fail after 2 s;
                    # the backlight shows as a dark layer (opacity 100 - level %);
                    # the tiles are clickable and run the real household rules
    make shots      # writes docs/screens/*.png (compare with docs/mockups/ via scripts/compare.py)
    make host-run DEVICE=wltdo-test-desk-host
                    # test neighbor "Desk Test" (wltdo-test-desk) in a window against the real HA:
                    # add it in HA as an ESPHome device at the Mac's LAN IP, port 6053
                    # (no tunnel, no OTA; common/connectivity_host.yaml)

Preview shows real LVGL output at the device's RGB565 depth; no Home Assistant needed
(`common/preview_mock.yaml` sets HA's status and drives `common/household_core.yaml` instead).

## Layout

    boards/    hardware only; each provides main_display, main_touch, backlight, chime_play (host-sdl = desktop preview)
    common/    base, ha entities/events, data layer, connectivity (offline detection; connectivity_sim
               = test-only failure simulation; connectivity_host = host builds' Wi-Fi stand-in),
               settings_state (local saved settings, Settings screen), alert (request chime),
               night_mode (night_active from the schedule; night_sim = test-only time offset),
               display_power (backlight: levels, fades, idle dimming, wake_screen), chime_visual (chime_play
               without a speaker), wifi_setup (hotspot, captive portal, saving/forgetting a network;
               wifi_setup_core = portable part, wifi_setup.h = device helpers, wifi_preset_* = test
               builds' choice of network), wireguard (secure link to pfSense; wireguard_link.h = link
               liveness; wireguard_off = the no-tunnel stand-in; wireguard_probe = test-only firewall
               probe), theme,
               ui/ (one file per page; debug_tunnel = the Tunnel debug page, only with WireGuard;
               debug_stub = the debug page of host builds)
    devices/   entry points: wltdo-<env>-<board>.yaml (sets env + board)

- `env` substitution drives names: devices `wltdo-${env}`, HA entities `dogs_${env}_*`,
  events `esphome.dogs_${env}_<event>`.
- Board capabilities are substitutions (e.g. `has_speaker`).
- Wi-Fi: no SSID in the YAML. With no network saved the screen shows the setup page: choose a
  network on the screen, or join the `WLTDO-Setup` hotspot (test: `WLTDO-Setup-Test`)
  with a phone and use the captive portal at 192.168.4.1. Settings › Wi-Fi › Forget clears it.
  Test devices pick `wifi_preset: "none"` (default, same as live) or `"secrets"` (also join
  `wifi_ssid`/`wifi_password` from secrets.yaml, for bench work).
- `secrets.yaml` and `.env` are gitignored. ESPHome reads secrets next to the device file, so
  `devices/secrets.yaml` is a symlink to the root file (created by `make setup`).

## Home Assistant helper

    scripts/ha get sensor.dogs_test_neighbor_status
    scripts/ha set input_select.dogs_test_neighbor_request sent
    scripts/ha event esphome.dogs_test_dogs_out
    make ha ARGS="get sensor.dogs_test_neighbor_status"
    scripts/ha traces automation.dogs_test_neighbor_events 3   # last traces + event data
    scripts/test-step3.sh       # guided tap test of the two main-screen buttons
    scripts/test-step4.sh       # guided test of the request states (Ask, On it, expiry)
    scripts/test-step5.sh       # guided test of the request alert (reads the device log for chimes)
    scripts/test-step6.sh       # guided test of the "No connection" screen (simulated and real outages)
    scripts/test-step7.sh       # guided test of the Settings screen (tabs, Dogs time in HA, persistence)
    scripts/test-step8.sh       # guided test of night mode and dimming (first touch only wakes, night wakes)
    scripts/test-step9.sh       # guided test of Wi-Fi setup (USB: first boot, keyboard, Forget, hotspot, portal)
    scripts/test-step10.sh      # guided test of the secure link (hotspot, probe, outages, sntp boot, live build)
    .venv/bin/python scripts/wg_handshake.py [test|live] [host] [port]   # does pfSense answer this peer?

## Secure link (WireGuard)

Devices with `has_wireguard: "true"` (all `wltdo-test-*` and `wltdo-live-*`) keep a
WireGuard tunnel to the pfSense router (`common/wireguard.yaml`); Home Assistant reaches the
screen through it, so the screen works from the neighbor's network.

| | test | live |
|---|---|---|
| tunnel address | 10.8.10.3 | 10.8.10.2 |
| keys (secrets.yaml) | `wg_private_key_test`, `wg_psk_test` | `wg_private_key_live`, `wg_psk_live` |

- Shared secrets: `wg_endpoint` (public DNS name), `wg_port`, `wg_peer_public_key` (pfSense's tunnel
  key), `ha_ip`, `admin_ip` (the Mac that runs `make ota` / `make logs`; give it a fixed IP). The
  device's allowed IPs are only `ha_ip/32` and `admin_ip/32` (test builds also the probe targets,
  see `common/wireguard_probe.yaml`).
- The tunnel needs the right time first, so it waits for `sntp_time`, not HA's time.
- A dead tunnel never reboots the screen (`reboot_timeout: 0s`); the "Secure link" pill turns
  orange and, after 30 s, "Can't reach next door's network" shows. The link counts as down when the
  router has been silent for 25 s (the device asks for a fresh handshake after 12 s of silence).
- `make ota` / `make logs` go to the tunnel address (`wifi: use_address`); the Mac must route
  10.8.10.0/24 to pfSense.
- Debug: long-press the clock › Network › Tunnel (address, endpoint, peer, handshake, uptime, boot
  timings; "Probe network" in test builds).

Pointing Home Assistant at the tunnel (once per device): Settings › Devices & services › ESPHome ›
the device's entry (e.g. "Who Let The Dogs Out (Test)") › ⋮ › Reconfigure › Host `10.8.10.3` (live
`10.8.10.2`), port 6053 › Submit. HA keeps the encryption key and entities. If the entry is
offline while the device is on the home LAN, HA's discovery can set the host back to its LAN
address; check it after bench work.

## Setup hotspot

The `WLTDO-Setup` hotspot is open (no password), as in the setup mockup. It is up while no
network is saved, and as a fallback once the saved network has been unreachable for 1 minute.
While it is up, anyone in range can join it and, through the captive portal:
- set the screen's Wi-Fi (point it at their own network), and
- upload firmware: ESPHome 2026.11.0's portal page has an "OTA Update" form (`/update`, accepted
  without a password while the portal is active; it is pulled in by `captive_portal`).

## Boards

| Board | Status |
|---|---|
| Guition ESP32-S3-4848S040 | main screen with working Ask / On it / Your-dogs buttons, request states, request alert (visual chime) and "No connection" screen, Settings screen (sliders button), night mode and idle dimming (first touch only wakes), Wi-Fi setup (setup screen, scan list, on-screen keyboard, hotspot + captive portal, Forget) + secure link (WireGuard to pfSense, "Secure link" offline case, firewall probe in test builds) + debug page with Night (time offset in test builds), Network and Tunnel pages (long-press the clock) |
| Waveshare ESP32-S3-Touch-LCD-4B | compile-only stub (`make build DEVICE=wltdo-test-waveshare`): placeholder pins, chime_play TODO (ES8311 speaker) |
