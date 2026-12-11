# Screen-owned neighbor state Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Each WLTDO screen owns its household's dog state, requests and timing settings as ESPHome entities, so HA works generically with any number of neighbor screens.

**Architecture:**
- The household rules live in a pure C++ header (`common/household.h`), unit-tested on the Mac.
- `common/household_core.yaml` runs those rules on the device and feeds the existing data-layer globals, so the UI keeps reading the same globals. The desktop preview uses this file too.
- `common/household.yaml` (devices only) exposes the state to HA as read-only entities, two API actions and one request event.
- On the HA side: aggregate template sensors, two scripts, a generic notification automation and the Dogs page rows. All are built directly in HA through the ha-mcp tools.

**Tech Stack:** ESPHome 2026.11.0 (pinned), LVGL, C++17 (host `c++` for unit tests), Home Assistant (template helpers, scripts, automations, button-card dashboard).

**Spec:** `docs/superpowers/specs/2026-12-11-screen-owned-state-design.md`

## Global Constraints

- CLI only: `make build|flash|ota|logs DEVICE=...`. Never use the ESPHome Builder. ESPHome stays at the `requirements.txt` pin.
- Boards stay hardware-only. The UI uses only `main_display`, `main_touch`, `backlight`, `chime_play`.
- Neighbor slug: `[a-z0-9]` only.
- Device name: `wltdo-${env}-${neighbor}`.
- Friendly name: `WLTDO ${env} ${neighbor}`, so entity ids come out as `wltdo_${env}_${neighbor}_*`.
- Live neighbor: `1807pasadena` / "Megan & Josh".
- Test neighbors (my call): `bench` / "Bench Test" (Guition and Waveshare) and `desk` / "Desk Test" (host build).
- Entities HA owns stay `dogs_${env}_*`. Device-owned entities are `wltdo_${env}_${neighbor}_*`.
- The only event the device sends is `esphome.dogs_${env}_request`, with data `neighbor`, `name`, `state` (none|sent|acknowledged) and `source: screen`.
- HA → device is only the API actions `acknowledge_request` and `ask_bring_in`, called as `esphome.wltdo_${env}_${neighbor}_<action>`.
- Number entity defaults, live / test:
  - `back_in_minutes` 15 / 10
  - `possibly_out_minutes` 5 / 5
  - `request_minutes` 20 / 2
  - `our_request_minutes` 20 / 2
- Chime, night and brightness settings stay local and `internal`.
- HA changes are made directly with the ha-mcp tools, a one-off exception to "Do not create anything in Home Assistant". Before any HA change, read the HA best-practices skill guide (`ha_get_skill_guide`). Before removing anything, search HA for every consumer of it.
- Notifications go to the people in today's `script.dogs_test_notify_phones`, for both envs, from one shared recipient script.
- Test-only code goes only in `wltdo-test-*` files. No `secrets.yaml` or `.env` in commits. No Claude attribution lines in commits.

## Review Focus

1. **Reboot during "out" with no network (time invalid).** The saved state stays, and the countdown resumes once the clock is valid; it does not snap to inside. Covered by the `tick_waits_for_valid_time` and `let_out_without_time` unit tests (Task 1).
2. **`ask_bring_in` while the dogs are inside, or while a request is already open.** Ignored, nothing changes, and the call is logged. Covered by the `ask_bring_in_rejected_*` unit tests (Task 1) and the HA script check in Task 5.
3. **Our status flips to inside while HA states are stale (after a reconnect).** The request to us is not cleared on a stale status. Covered by the `tick_ignores_stale_status` unit test (Task 1).
4. **"Letting out" tapped during the offline screen.** The tile still works, the countdown shows, and Ask stays disabled. Covered by the preview check in Task 2 (W key, then click the right tile).
5. **One screen offline while On it is pressed in HA.** The other screens are acknowledged, the script does not fail on the unreachable one, and the aggregate count ignores it. Covered by the Task 5 check (stop the host build, run `script.dogs_test_ack_requests`).

---

### Task 1: Household rules as a pure, tested C++ header

**Files:**
- Create: `common/household.h`
- Create: `tests/household_test.cpp`
- Modify: `Makefile` (add a `test` target)

**Interfaces:**
- Produces (namespace `hh`, header-only, no ESPHome includes):
  - `enum Dogs : int { INSIDE = 0, POSSIBLY_OUT = 1, OUT = 2 };`
  - `struct State { int dogs, back_in_at, possibly_until, req_to_us, req_to_us_at, our_req, our_req_at; };`
    - All zero = inside, nothing open.
    - `req_to_us`: 0 none, 1 sent, 2 acknowledged.
    - `our_req`: 0 none, 1 asked, 2 acknowledged.
    - Times are epoch seconds; 0 means unset.
  - `struct Settings { int back_in_min, possibly_min, request_min, our_request_min; };`
  - `bool let_out(State&, int now, const Settings&)`: `dogs = OUT`, `back_in_at = now + back_in_min*60`, or 0 when `now <= 0`; `possibly_until = 0`.
  - `bool back_in(State&)`: `dogs = INSIDE`, clears `back_in_at`, `possibly_until` and `our_req` (+ `our_req_at`).
  - `bool ask(State&, int now, int status_code, bool online)`: only when `online`, `status_code` is 2 or 3, and `req_to_us == 0`. Sets 1 and stamps `req_to_us_at = now`.
  - `bool on_it(State&)`: `our_req` 1 → 2.
  - `bool ack_request(State&)`: `req_to_us` 1 → 2 (HA action).
  - `bool ask_bring_in(State&, int now)`: only when `dogs != INSIDE` and `our_req == 0`. Sets 1 and stamps `our_req_at` (HA action).
  - `bool tick(State&, int now, const Settings&, int status_code, bool status_fresh)`. Called every second. Returns true when anything changed. With `now <= 0` it does nothing, except leave the state as it is. Rules in order:
    1. `OUT` with `back_in_at == 0` → set `back_in_at = now + back_in_min*60`.
    2. `OUT` and `now >= back_in_at` → `POSSIBLY_OUT`, with `possibly_until = now + possibly_min*60`.
    3. `POSSIBLY_OUT` and `now >= possibly_until` → `INSIDE`, which clears `our_req`.
    4. `req_to_us != 0` and (`status_fresh && status_code == 1`, or `now >= req_to_us_at + request_min*60`) → 0.
    5. `our_req != 0` and `now >= our_req_at + our_request_min*60` → 0.
  - Every function returns true only when the state changed.
- Note: the spec's "Back in while asked passes through acknowledged" is not modelled. HA sees `our_request` go straight to `none`, and nothing in HA depends on the intermediate step.

- [ ] **Step 1: Write the failing tests** in `tests/household_test.cpp`. Use plain `assert` and a `main` that runs each `test_*` and prints `ok`. Use `S = {15, 5, 20, 20}` and `T = 1'000'000`.
  - `let_out_sets_countdown`: `let_out(s,T,S)` → `dogs==OUT`, `back_in_at==T+900`.
  - `let_out_without_time`: `let_out(s,0,S)` → `OUT`, `back_in_at==0`; then `tick(s,T,S,1,true)` → `back_in_at==T+900`.
  - `tick_waits_for_valid_time`: an `OUT` state with `back_in_at==T-1`, ticked with `now=0`, is unchanged.
  - `auto_back_in_goes_possibly_out`: tick at `T+900` → `POSSIBLY_OUT`, `possibly_until==T+900+300`; tick at `T+1200` → `INSIDE`.
  - `back_in_clears_our_request`: after `ask_bring_in`, `back_in` → `our_req==0`.
  - `possibly_out_to_inside_clears_our_request`: same, via tick expiry.
  - `ask_needs_online_and_our_dogs_out`: `ask(s,T,1,true)` → false; `ask(s,T,3,false)` → false; `ask(s,T,2,true)` → true, `req_to_us==1`; a second ask → false.
  - `request_clears_when_ours_inside`: tick with `(1, true)` → `req_to_us==0`.
  - `tick_ignores_stale_status`: tick with `(1, false)` → `req_to_us` unchanged.
  - `request_expires`: tick at `req_to_us_at + 1200` → 0.
  - `ack_request_only_from_sent`: from 0 → false; from 1 → 2; from 2 → false.
  - `ask_bring_in_rejected_when_inside`: false, `our_req==0`.
  - `ask_bring_in_rejected_when_open`: a second call → false.
  - `ask_bring_in_accepted_when_possibly_out`: true.
  - `on_it_only_from_asked`: 1 → 2; otherwise false.
  - `our_request_expires`: tick at `our_req_at + 1200` → 0.
- [ ] **Step 2: Add `test:` to the Makefile** that runs `c++ -std=c++17 -Wall -Icommon tests/household_test.cpp -o .test/household && .test/household`. Add `.test/` to `.gitignore` and `test` to `.PHONY`.
- [ ] **Step 3: Run `make test`.** Expected: compile error, because `household.h` does not exist yet.
- [ ] **Step 4: Implement `common/household.h`** to the interface above. Add a header comment pointing to the spec.
- [ ] **Step 5: Run `make test`.** Expected: prints `ok` and exits 0.
- [ ] **Step 6: Commit:** `git add common/household.h tests/household_test.cpp Makefile .gitignore && git commit -m "Household rules: pure C++ state machine with unit tests"`

### Task 2: Run the rules on the screen (portable part, preview first)

**Files:**
- Create: `common/household_core.yaml`
- Modify:
  - `common/dogs_globals.yaml` (add `their_dogs`)
  - `common/ui/main_actions.yaml`
  - `common/ui/main.yaml`
  - `common/alert.yaml`
  - `common/ui/settings.yaml` (Dogs tab)
  - `common/preview_mock.yaml`
  - `devices/preview-host.yaml` (include `household_core`)
  - `docs/screens/*.png` (regenerated)

**Interfaces:**
- Consumes: `hh::*` from Task 1.
- Produces:
  - Globals:
    - Saved (`restore_value: true`): `hh_dogs`, `hh_back_in_at`, `hh_possibly_until`, `hh_req_to_us`, `hh_req_to_us_at`, `hh_our_req`, `hh_our_req_at`.
    - Settings, saved: `hh_back_in_min`, `hh_possibly_min`, `hh_request_min`, `hh_our_request_min`, with initial values from substitutions `default_back_in_min`, `default_possibly_min`, `default_request_min`, `default_our_request_min`.
  - Data-layer globals kept and filled from `hh_*`: `their_out` (= dogs OUT), `out_ends_at`, `their_req`, `our_req`, `their_req_at`, `our_req_at`, `back_in_min`, plus the new `their_dogs` (0 inside, 1 possibly out, 2 out).
  - Scripts:
    - `hh_let_out`, `hh_back_in`, `hh_ask`, `hh_on_it`: UI taps.
    - `hh_ack_request`, `hh_ask_bring_in`: HA actions; the preview keys call them too.
    - `hh_set_setting(name: string, value: int)`, for `back_in`, `possibly`, `request`, `our_request`.
    - Hook `household_changed`: runs after any change. It copies to the data layer, runs `dogs_changed` and flushes preferences (reuse `settings_save`). Task 3 extends it.
  - A 1 s `interval` that runs `hh::tick` with `status_code` and `ha_fresh`.
  - `hh_ask` passes `online = api_up && ha_fresh`.

- [ ] **Step 1: Write `household_core.yaml`.** It holds the globals and scripts above, with `#include "household.h"` through `esphome: includes`. Load/store between the `hh_*` globals and an `hh::State` happens inside each lambda. `their_req` / `our_req` changes go through the existing `dogs_set_their_req` / `dogs_set_our_req`, so `their_ack_at` is still stamped. Then overwrite `their_req_at` / `our_req_at` from `hh_*`, so they survive a reboot.
- [ ] **Step 2: Rewrite the taps in `main_actions.yaml`:**
  - The Your-dogs tile calls `hh_let_out` / `hh_back_in` at once and works whatever `api_up` is.
  - On it calls `hh_on_it`.
  - Ask calls `hh_ask`. It keeps the `api_up` gate, the unreachable footer and the 3 s lockout.
  - Remove `mine_sending`, `mine_expect`, `ack_sending` and the 5 s confirmation waits.
- [ ] **Step 3: Change `main.yaml`:**
  - "Bring yours in?" and the On it tile need `their_dogs != 0`, not `their_out`.
  - The countdown shows offline too: drop `&& !off`, since the state is local.
  - On the offline screen the Your-dogs tile stays enabled and tappable. Only the left tile uses `OPA_OFF`, unless it is On it.
  - Remove the "Sending…" text on the right tile.
- [ ] **Step 4: Change `alert.yaml`:** `want` uses `id(their_dogs) != 0` instead of `id(their_out)`. The other conditions are unchanged.
- [ ] **Step 5: Change the Dogs tab in `settings.yaml`:**
  - Steps call `hh_set_setting("back_in", next)` directly, with the same options 10/15/20/30/45/60.
  - Remove `dogs_pending_min`, `dogs_minutes_send` and the revert.
  - Update the header comment.
- [ ] **Step 6: Change `preview_mock.yaml`:**
  - Remove the mocked `ev_ack` / `ev_dogs_out` / `ev_dogs_in` / `ev_back_in_minutes` and the HA-timer mock.
  - Remove the mocked `ev_request` too: taps no longer call events. Only `household.yaml` (Task 3, devices only) fires the request event, so the preview needs no stub.
  - Key B → `hh_let_out` / `hh_back_in`.
  - R cycles through `hh_ask` (forcing online), `hh_ack_request`, then clear.
  - O → `hh_ask_bring_in`, then `hh_on_it`, then clear. Going to asked first lets the dogs out when inside, as today.
  - The mock settings defaults set the four `hh_*` minutes. `preview-host.yaml` sets the test defaults as substitutions.
  - Update the key help in `devices/preview-host.yaml` and the README.
- [ ] **Step 7: Run `make test && make preview`.** Expected:
  - B shows OUT with a countdown, and auto back in after the time.
  - O starts "Bring yours in?" while out, and also while possibly out.
  - W, then wait 3 s: the offline card shows, the right tile still toggles and counts down, and Ask is disabled.
  - The Settings › Dogs step changes the value at once.
- [ ] **Step 8: Run `make shots`.** Then use `scripts/compare.py` on `main-offline-*`. Expected: the only differences from before are the right tile, now enabled, and its countdown. Commit the regenerated `docs/screens/*.png`.
- [ ] **Step 9: Commit:** `git commit -am "Screen owns the household state: local rules, offline dog buttons, preview"` (add new files first).

### Task 3: Expose the state to HA; new device identity

**Files:**
- Create: `common/household.yaml` (devices only)
- Modify:
  - `common/ha.yaml`: keep only `neighbor_status`; replace the five event scripts with `ev_request_changed`
  - `common/dogs_state.yaml`: remove every mapping except `neighbor_status`
  - `common/ui/debug.yaml`: rows show `hh_*` instead of the removed imports
  - `common/base.yaml`: name `wltdo-${env}-${neighbor}`
  - `Makefile`: default `DEVICE`, comments
  - `scripts/test-step10.sh`: device names and build paths
- Rename (git mv) and edit:
  - `devices/wltdo-test-guition.yaml` → `devices/wltdo-test-bench-guition.yaml`
  - `devices/wltdo-test-waveshare.yaml` → `devices/wltdo-test-bench-waveshare.yaml`
  - `devices/wltdo-live-guition.yaml` → `devices/wltdo-live-1807pasadena-guition.yaml`

**Interfaces:**
- Consumes: the `household_changed` hook, the `hh_*` globals and the `hh_ack_request` / `hh_ask_bring_in` / `hh_set_setting` scripts from Task 2.
- Produces, as HA entities (names as written; ESPHome slugs them):
  - text sensors:
    - "Neighbor name" (constant `${neighbor_name}`)
    - "Dogs" (inside|possibly_out|out)
    - "Request to us" (none|sent|acknowledged)
    - "Our request" (none|asked|acknowledged)
  - timestamp sensors (`device_class: timestamp`, unknown when 0): "Back in at", "Request to us at"
  - numbers, `entity_category: config`, `mode: box`, with `set_action` calling `hh_set_setting`:
    - "Back in minutes" (1–60)
    - "Possibly out minutes" (0–60)
    - "Request minutes" (1–60)
    - "Our request minutes" (1–60)
  - `api: actions:` `acknowledge_request` and `ask_bring_in`, with no parameters, calling the `hh_*` scripts.
  - Script `ev_request_changed`: fires `esphome.dogs_${env}_request` with `neighbor: ${neighbor}`, `name: ${neighbor_name}`, `state`, `source: screen`. Runs from `household_changed` only when `hh_req_to_us` changed.
- Device file substitutions:
  - `neighbor`, `neighbor_name`, `friendly_name: "WLTDO ${env} ${neighbor}"`
  - the four `default_*_min` values from Global Constraints
  - Secret names stay `wg_private_key_test` / `_live` (my call: no secret churn).

- [ ] **Step 1: Write `household.yaml`** to the interface. Include it in the three device files after `state:`, and `household_core.yaml` before it.
- [ ] **Step 2: Trim `ha.yaml` and `dogs_state.yaml`, then fix `debug.yaml`.** Then `grep -rn "neighbor_request\|our_request\|neighbor_out\|ev_dogs\|ev_ack\|ev_back_in" common devices`. Expected: no hits outside the new files' names.
- [ ] **Step 3: Rename the devices and set the substitutions.** Update `base.yaml`, the Makefile and test-step10.
- [ ] **Step 4: Build.** Run:
  - `make build DEVICE=wltdo-test-bench-guition`
  - `make build DEVICE=wltdo-test-bench-waveshare`
  - `make build DEVICE=wltdo-live-1807pasadena-guition`
  - `make preview` (still runs)

  Expected: all succeed. `grep -c wireguard_probe devices/.esphome/build/wltdo-live-1807pasadena/src/main.cpp` gives 0, so no test code ships live.
- [ ] **Step 5: Flash the test board** with `make flash DEVICE=wltdo-test-bench-guition`. Over USB is fine: the mDNS name changed.
- [ ] **Step 6: Add the device to HA** (Settings › Devices & services › ESPHome, host `10.8.10.3`). It is a new name, so it may need a new entry; remove the old offline `wltdo-test` entry once the new one works.
- [ ] **Step 7: Check in HA with ha-mcp:**
  - `sensor.wltdo_test_bench_dogs` exists.
  - Tap Letting out on the screen: the sensor shows `out` and `sensor.wltdo_test_bench_back_in_at` shows a time.
  - Call `esphome.wltdo_test_bench_ask_bring_in`: the screen chimes.
  - Tap Ask on the screen: `esphome.dogs_test_request` with `name: Bench Test` shows in the event log (`scripts/ha traces` or the HA logbook).
- [ ] **Step 8: Commit:** `git commit -m "Expose household state to HA: entities, two actions, request event; per-neighbor device names"`

### Task 4: Second test screen on the Mac (host build against real HA)

**Files:**
- Create: `devices/wltdo-test-desk-host.yaml`
- Create: `common/connectivity_host.yaml` (Wi-Fi stand-in for the host)
- Modify: `Makefile` (add a `host-run` target), `README.md`

**Interfaces:**
- Consumes: `household_core.yaml` and `household.yaml` (Tasks 2–3), `wireguard_off.yaml`, `connectivity_core.yaml`.
- Produces: a runnable test neighbor `wltdo-test-desk`:
  - `neighbor: desk`, `neighbor_name: "Desk Test"`, `has_wireguard: "false"`
  - The API is on port 6053 at the Mac's LAN address.
  - `connectivity_host.yaml` extends `connectivity_read` with `layer_wifi = true`, `layer_tunnel = true`, and `layer_ha` from `api.connected: state_subscription_only: true`. It does not include `wifi_setup.yaml`; set `wifi_saved` true if the core needs it.

- [ ] **Step 1: Write the device file.** Base it on `preview-host.yaml`'s packages, but use the real data layer (`ha`, `state`, `household_core`, `household`) instead of `preview_mock`. Use `api` + `time` (homeassistant + sntp) directly if `base.yaml` doesn't build on host; leave out `ota` if host doesn't support it.
- [ ] **Step 2: Add the Makefile target** `host-run: setup` that compiles `$(CONFIG)` and runs `devices/.esphome/build/$(NAME)/.pioenvs/$(NAME)/program`. Add a README line.
- [ ] **Step 3: Run `make host-run DEVICE=wltdo-test-desk-host`.** Expected: the SDL window opens. The setup page must not show; the main page shows "Checking…" until HA connects.
- [ ] **Step 4: Add it in HA** as an ESPHome device at the Mac's LAN IP. Expected: `sensor.wltdo_test_desk_dogs` exists and the screen shows our status.
- [ ] **Step 5: Commit:** `git commit -m "Desk test neighbor: host build against real HA, no tunnel"`

### Task 5: HA generic layer (test env first): sensors, scripts, notifications

**Files:** none in the repo. HA changes through ha-mcp. Record what was created in `docs/state-diagrams.md` in Task 8.

**Interfaces:**
- Consumes: `sensor.wltdo_<env>_<n>_{dogs,request_to_us,our_request,neighbor_name,request_to_us_at}`, plus the actions and the event from Task 3.
- Produces (per env `p` = `dogs_test_` / `dogs_live_`; build test now, live in Task 7):
  - `sensor.p_neighbor_requests`: a template sensor.
    - State: the count of screens whose `request_to_us` is `sent` or `acknowledged`.
    - Attribute `requests`: a list of `{neighbor, name, state, at}`.
    - Discovery: `states.sensor | selectattr('entity_id','match','sensor\\.wltdo_<env>_[a-z0-9]+_request_to_us$')`.
    - Screens whose state is `unavailable`/`unknown` don't count.
  - `sensor.p_neighbors_out`: the count of screens whose `dogs` is `out` or `possibly_out`. Attribute `neighbors`: a list of `{neighbor, name, dogs, our_request}`, including offline screens, which get `dogs: offline`.
  - `script.p_ack_requests`: for each `sent` screen, calls `esphome.wltdo_<env>_<n>_acknowledge_request`, with `continue_on_error: true`.
  - `script.p_ask_neighbor` (field `neighbor`): calls `esphome.wltdo_<env>_<neighbor>_ask_bring_in`.
  - `script.dogs_notify_phones`: the shared recipient list, with today's people from `script.dogs_test_notify_phones`.
  - Automation "Dogs p Neighbor Request Phones":
    - Trigger: event `esphome.p_request`.
    - `sent`: notify with title/message "<name> asked you to bring the dogs in". With more than one open, list every name from `sensor.p_neighbor_requests`. Buttons On it → `script.p_ack_requests`; Back in → today's override-inside action. Tag `p_neighbor_request`, opening `/lovelace/dogs` (live) or `/lovelace/dogs-test`.
    - `acknowledged`: update the notification.
    - Also triggered by `sensor.p_neighbor_requests` going to 0: `clear_notification` for the tag.

- [ ] **Step 1: Read the skill guide** (`ha_get_skill_guide`) and the reference files it points to for template sensors, scripts and automations.
- [ ] **Step 2: Find the existing pieces.** Read the existing automations (Dogs test Lifecycle, Neighbor Events, Neighbor Request Phones) and `script.dogs_test_notify_phones`. Search for every consumer of the helpers the spec removes; list them in the task report.
- [ ] **Step 3: Create the test-env items above.**
- [ ] **Step 4: Check with two screens** (bench + desk):
  - Ask on both → count 2, and one notification lists both names.
  - Run `script.dogs_test_ack_requests` → both screens show "on it".
  - Stop `host-run`, Ask on bench, run the ack script → bench is acknowledged, the script trace shows no error, and desk shows `offline` in `sensor.dogs_test_neighbors_out`.
  - Set our override to inside → both requests clear, and the notification is removed.
  - `script.dogs_test_ask_neighbor` with `neighbor: bench` while bench is inside → nothing changes, and the device log shows the rejection.

### Task 6: HA Dogs page rows (test view)

**Files:** none in the repo; the Overview dashboard through ha-mcp.

**Interfaces:**
- Consumes: Task 5's sensors and scripts, and the existing `button_card_templates` (prefix variable).
- Produces: in `/lovelace/dogs-test`:
  - **Card:** with requests open, "Bring yours in?" plus "<name> asked at h:mm AM" for one request, or "N neighbors asked" for more. Otherwise a summary: "All neighbors' dogs inside", or "<n> neighbors' dogs out".
  - **Left tile:** On it → `script.p_ack_requests`.
  - **Right tile:** our dogs, unchanged.
  - **Rows:** one per screen in `sensor.p_neighbors_out`'s full list, showing name and dogs state. Ask while out or possibly out → `script.p_ask_neighbor`; then "Asked · waiting" / "Asked · they're on it"; "Offline" when unavailable.

- [ ] **Step 1: Check whether `auto-entities` is installed** (`ha_get_hacs_info`). Use it for the rows; otherwise use one `button-card` with a custom_fields template looping over the attribute list. Keep the colours from the existing templates.
- [ ] **Step 2: Build the test view.** Take a screenshot with `ha_get_camera_image`; if that isn't possible, ask the user to look.
- [ ] **Step 3: Check:** Ask from the desk row → the desk screen chimes. On it → every open request is acknowledged.

### Task 7: Cut over: remove the old test helpers, then do live

**Files:**
- Modify: `scripts/test-step1.sh`, `test-step3.sh`, `test-step4.sh`, `test-step5.sh`, `test-step7.sh`, `test-step10.sh` (use the new entities and actions)

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Update the test-step scripts.**
  - Set state through the actions or screen taps and read `sensor.wltdo_test_bench_*`.
  - test-step7 checks the Dogs tab against `number.wltdo_test_bench_back_in_minutes`.
  - Run `scripts/test-step3.sh`, `test-step4.sh`, `test-step5.sh` and `test-step7.sh` against the bench board. Expected: all pass.
- [ ] **Step 2: Remove the old test items in HA.**
  - Remove `dogs_test_` `neighbor_out` (boolean and timer), the `neighbor_request` timer and select, the `our_request` select, the four input_numbers and `sensor.dogs_test_neighbor_dogs(_are)`.
  - Remove the neighbor parts of Dogs test Lifecycle, Neighbor Events, and the old phones automation.
  - Fix every consumer found in Task 5 Step 2 first.
  - Check `ha_get_logs` for template or automation errors. Expected: none.
- [ ] **Step 3: Live.**
  - Build the live items from Tasks 5–6 for `dogs_live_` (`/lovelace/dogs`).
  - When nothing is open, run `make ota DEVICE=wltdo-live-1807pasadena-guition` through the tunnel, then add the device in HA (host `10.8.10.2`).
  - Check that `sensor.wltdo_live_1807pasadena_neighbor_name` is "Megan & Josh".
  - Then remove the old live helpers and automations as in Step 2.
- [ ] **Step 4: Commit:** `git commit -am "Guided tests use the screen-owned entities"`

### Task 8: Docs and project rules

**Files:**
- Modify:
  - `CLAUDE.md` (naming rule: HA-owned entities are `dogs_${env}_*`; screen-owned are `wltdo_${env}_${neighbor}_*`; the HA-changes exception stays out of CLAUDE.md)
  - `README.md`
  - `docs/architecture.md` §3, §4, §6, §7, §14, §15, §17, §18
  - `docs/state-diagrams.md` §2–4 (the rules now on the device; the HA aggregates, scripts and automation names)
  - `docs/security-review.md` and `docs/screen-owner-privacy-and-security.md`: HA can read the household state and four settings, set the settings, and call two actions

- [ ] **Step 1: Update each file.** Then run `grep -rn "neighbor_out_minutes\|input_select.dogs_.*_request\|wltdo-test-guition\|ev_dogs" README.md CLAUDE.md docs scripts Makefile`. Expected: no stale hits, apart from history in `docs/superpowers/`.
- [ ] **Step 2: Commit:** `git commit -am "Docs: screen-owned neighbor state, multiple neighbors"`
