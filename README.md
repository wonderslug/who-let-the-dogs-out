# dog-screen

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

    make build DEVICE=dog-screen-test-guition
    make flash DEVICE=dog-screen-test-guition [PORT=/dev/cu.wchusbserial2110]   # USB, first time
    make ota   DEVICE=dog-screen-test-guition [HOST=dog-screen-test.local]      # network
    make logs  DEVICE=dog-screen-test-guition
    make clean

## Desktop preview

    make preview    # SDL window on the Mac (brew install sdl2); keys 1/2/3/0 status, B their_out,
                    # R cycle their_req, O cycle our_req (O to 1 starts the alert), F fail next tap,
                    # W/L/H simulate Wi-Fi/secure link/HA down (3 s delay), C chime interval,
                    # M chime on/off, T test chime, J night on/off (time offset), D dim now;
                    # the backlight shows as a dark layer (opacity 100 - level %);
                    # the tiles are clickable (mock answers after 300 ms)
    make shots      # writes docs/screens/*.png (compare with docs/mockups/ via scripts/compare.py)

Preview shows real LVGL output at the device's RGB565 depth; no Home Assistant needed
(`common/preview_mock.yaml` sets the data-layer globals instead).

## Layout

    boards/    hardware only; each provides main_display, main_touch, backlight, chime_play (host-sdl = desktop preview)
    common/    base, ha entities/events, data layer, connectivity (offline detection; connectivity_sim
               = test-only failure simulation), settings_state (local saved settings, Settings screen), alert (request
               chime), night_mode (night_active from the schedule; night_sim = test-only time offset),
               display_power (backlight: levels, fades, idle dimming, wake_screen), chime_visual (chime_play
               without a speaker), theme,
               ui/ (one file per page)
    devices/   entry points: dog-screen-<env>-<board>.yaml (sets env + board)

- `env` substitution drives names: devices `dog-screen-${env}`, HA entities `dogs_${env}_*`,
  events `esphome.dogs_${env}_<event>`.
- Board capabilities are substitutions (e.g. `has_speaker`).
- Wi-Fi: live devices have no SSID and are provisioned via the fallback AP + captive portal.
  Test devices use `wifi_ssid`/`wifi_password` from secrets (`common/wifi_test.yaml`).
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

## Boards

| Board | Status |
|---|---|
| Guition ESP32-S3-4848S040 | main screen with working Ask / On it / Your-dogs buttons, request states, request alert (visual chime) and "No connection" screen, Settings screen (sliders button), night mode and idle dimming (first touch only wakes) + debug page with Night (time offset in test builds) and Network pages (long-press the clock) |
| Waveshare ESP32-S3-Touch-LCD-4B | compile-only stub (`make build DEVICE=dog-screen-test-waveshare`): placeholder pins, chime_play TODO (ES8311 speaker) |
