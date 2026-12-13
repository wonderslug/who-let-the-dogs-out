# Who Let The Dogs Out (WLTDO): architecture and design

A wall-mounted touchscreen at a neighbor's house. It shows whether our dogs are in the backyard,
lets the neighbor say when they let their own dogs out, and lets each household ask the other to
bring their dogs in. There can be several neighbors, each with their own screen.

This document covers the whole system: what runs where, how the firmware is put together, how
state moves between the screens and Home Assistant, and the design decisions behind it. The
rules that decide each dog and request state, on HA and on the screen, are in
[state-diagrams.md](state-diagrams.md). Commands and setup steps are in the
[README](../README.md).

## Contents

1. [Context](#1-context)
2. [Design principles](#2-design-principles)
3. [Naming and perspective](#3-naming-and-perspective)
4. [Firmware composition](#4-firmware-composition)
5. [Runtime architecture on the device](#5-runtime-architecture-on-the-device)
6. [The Home Assistant contract](#6-the-home-assistant-contract)
7. [Data flow](#7-data-flow)
8. [Connectivity and the offline screen](#8-connectivity-and-the-offline-screen)
9. [Secure link (WireGuard)](#9-secure-link-wireguard)
10. [Wi-Fi setup](#10-wi-fi-setup)
11. [Request alert and chime](#11-request-alert-and-chime)
12. [Display power and night mode](#12-display-power-and-night-mode)
13. [Pages and navigation](#13-pages-and-navigation)
14. [Local settings](#14-local-settings)
15. [Build variants and environments](#15-build-variants-and-environments)
16. [Development and test workflow](#16-development-and-test-workflow)
17. [Security](#17-security)
18. [Known limits and open work](#18-known-limits-and-open-work)

---

## 1. Context

Our yard shares a fence with each neighbor's. Our dogs and a neighbor's dogs should not be in
their yards at the same time.

- Our side runs Home Assistant. Cameras and the patio door tell HA whether our dogs are
  out. We use an HA Dogs page and phone notifications.
- Each neighbor has a WLTDO screen, an ESP32-S3 touch panel running ESPHome and LVGL, on the
  neighbor's own Wi-Fi. The screen owns that household's side: their dogs, the auto back in
  countdown, the requests in both directions and their timings.

A screen has no HA of its own. It reaches ours over a WireGuard tunnel to our pfSense
router. Neighbors don't see each other: each screen shows only our side.

```mermaid
flowchart TB
    subgraph NeighborHouse["Neighbor's house (one per screen)"]
        N(["Neighbor"])
        S["WLTDO screen<br/>ESP32-S3 · ESPHome · LVGL"]
        NW["Neighbor's Wi-Fi"]
        N -- touch --> S
        S -- Wi-Fi --> NW
    end

    NW -- "Internet<br/>(WireGuard UDP)" --> PF

    subgraph OurHouse["Our house"]
        PF["Router<br/>WireGuard peer, firewall"]
        subgraph HomeAssistant["Home Assistant"]
            HA["Core<br/>state"]
            ESPHOME["Device Admin <br/>updates / logs"]
        end
        DOOR["Sensors"]
        SCREEN["Screens"]
        PH(["Our phones<br/>notifications"])
        PAGE(["HA Dogs page"])
        PF -- "tunnel 10.8.10.0/24" --- HA
        DOOR --> HA
        SCREEN --> HA
        HA --> PH
        HA --- PAGE
        ESPHOME -. "via Router" .-> PF
    end
```

What each side does:

| Need | Neighbor (screen) | Us (HA page, phones) |
|---|---|---|
| Are the other household's dogs out? | Status card: our dogs Inside / Possibly Outside / Outside | Card: summary of every neighbor; one row per screen |
| "I'm letting mine out" / "back in" | Right tile: Letting out / Back in (works offline) | Right tile: override out / inside |
| "Please bring yours in" | Left tile: Ask (needs the link) | A neighbor's row: Ask, while their dogs are out or possibly out |
| Answer a request | Left tile: On it (plus chime; works offline) | On it (page or notification) answers every open request |

<p>
<img src="screens/main-out.png" width="240" alt="Main screen: our dogs Outside">
<img src="screens/main-bring-in.png" width="240" alt="Main screen: Bring yours in? request">
<img src="screens/main-offline-tunnel.png" width="240" alt="Main screen: No connection, secure link down">
</p>

## 2. Design principles

| Principle | What it means in the code |
|---|---|
| Each side owns its own household | The screen owns its household's state and applies the rules itself (`common/household.h`, unit tested). HA owns our dogs' status. Each side only reads the other's; HA can ask a screen to do two things, and the screen decides ([§6](#6-the-home-assistant-contract), [§7](#7-data-flow)). |
| Any number of neighbors | Nothing in HA is built per neighbor. HA finds screens by device model `wltdo` and device name, and its scripts, automation and Dogs page work over the list. |
| One codebase, many boards | `boards/` holds hardware only and exposes a fixed set of ids. `common/` holds everything else and uses only those ids ([§4.2](#42-the-board-contract)). |
| Two environments, fully separate | `env` (`live` / `test`) is in every HA entity, event, action, device name and hotspot. Test and live can run side by side without touching each other. |
| Test code never ships live | Failure simulation, the night time offset and the firewall probe live in files that only `wltdo-test-*` devices include. |
| No HA actions from the device | The device uses `homeassistant.event`, so the HA integration never needs "allow device to perform HA actions". The only event left is the request change, which drives phone notifications. |
| Narrow ownership | One file owns each cross-cutting concern: the backlight (`display_power`), `night_active` (`night_mode`), `api_up` / `offline_reason` (`connectivity_core`), the household state (`household_core`). Others call in through scripts. |
| The UI looks like the mockups | `docs/mockups/` are the design. `make shots` renders `docs/screens/` from the real LVGL code, and `scripts/compare.py` / `bboxes.py` diff the two. |
| An outage never reboots the screen | Tunnel and API reboot timeouts are off or deferred. The screen reports the failing layer instead of restarting. |

## 3. Naming and perspective

HA and the device name things from HA's (our) side. On the device, "their" means the
neighbor's, who is the person standing at the screen. The UI text speaks to the neighbor.

Each device file sets `env`, `neighbor` (a slug, `[a-z0-9]` only, so ids stay unambiguous) and
`neighbor_name` (the display name HA shows; no `"` or `\`, because it goes into a C++ string
literal). The device is `wltdo-${env}-${neighbor}`, with the
friendly name "WLTDO ${env} ${neighbor}".

- Entities HA owns are `dogs_${env}_*` (`p` below). The screen's event is
  `esphome.dogs_${env}_request`.
- Entities the screen owns belong to its device. ESPHome names them `wltdo_${env}_${neighbor}_*`
  (`w` below), but HA puts the device's area in front when it has one: the bench screen in
  "Whole House" has `sensor.whole_house_wltdo_test_bench_dogs`. HA therefore never finds screen
  entities by id pattern ([§6](#6-the-home-assistant-contract)).
- The screen's API actions are `esphome.wltdo_${env}_${neighbor}_<action>`; actions don't get
  the area prefix.

| Device global (UI) | Saved state (`household_core`) | HA entity | Meaning | Screen shows it as |
|---|---|---|---|---|
| `status_code` | — | `sensor.p_neighbor_status` (HA's, read) | Our dogs, as the neighbor may see them | Status card |
| `their_dogs`, `their_out` | `hh_dogs` | `sensor.w_dogs` | Neighbor's dogs: inside / possibly_out / out | Right tile "YOUR DOGS · IN / MAYBE OUT / OUT" |
| `out_ends_at` | `hh_back_in_at` | `sensor.w_back_in_at` | Neighbor's auto back in time | "Auto back in m:ss" |
| — | `hh_possibly_until` | — | When possibly out falls back to inside | "May still be outside" |
| `their_req` | `hh_req_to_us`, `hh_req_to_us_at`, `hh_req_to_us_ack_at` | `sensor.w_request_to_us`, `sensor.w_request_to_us_at` | Neighbor asked us to bring ours in; the acknowledge time is saved too, so the footer keeps it after a reboot | Left tile "Asked · waiting / on it" |
| `our_req` | `hh_our_req`, `hh_our_req_at` | `sensor.w_our_request` | We asked the neighbor to bring theirs in | Card "Bring yours in?", left tile "On it", chime |
| `back_in_min` | `hh_back_in_min` | `number.w_back_in_minutes` | Auto back in length | Settings › Dogs |
| — | `hh_possibly_min`, `hh_request_min`, `hh_our_request_min` | `number.w_possibly_out_minutes`, `number.w_request_minutes`, `number.w_our_request_minutes` | The other three timings | — |
| — | — | `sensor.w_neighbor_name` | The display name | — |

## 4. Firmware composition

### 4.1 Layers and packages

A device is a single YAML entry point in `devices/` that sets substitutions (`env`,
`neighbor`, `neighbor_name`, board, tunnel address, keys, the four timing defaults) and includes
ESPHome packages. Every package is a small file with
one job. Behaviour is wired across files with ESPHome's `!extend`: a file declares a hook
script, and other files add steps to it.

```mermaid
flowchart TB
    DEV["devices/wltdo-{env}-{neighbor}-{board}.yaml<br/>substitutions: env, neighbor, neighbor_name,<br/>board, wg_address, keys, timing defaults"]

    subgraph HW["Hardware: boards/"]
        B1["guition-4848s040"]
        B2["waveshare-s3-touch-lcd-4b<br/>(speaker; the live screen)"]
        B3["host-sdl<br/>(desktop preview)"]
    end

    subgraph PLAT["Platform"]
        BASE["base<br/>name, API, OTA, clocks"]
        WIFI["wifi_setup + wifi_setup_core<br/>(+ wifi_preset_* in test)"]
        WG["wireguard / wireguard_off"]
        THEME["theme<br/>fonts, colours, icons"]
    end

    subgraph DATA["Data layer"]
        HAY["ha<br/>our status import + request event"]
        STATE["dogs_state + dogs_globals<br/>status → globals, dogs_changed"]
        HH["household_core + household.h<br/>screen-owned state and rules (saved)"]
        HHA["household<br/>entities, two API actions"]
        CONN["connectivity + connectivity_core<br/>(connectivity_host on host builds)<br/>layers, api_up, offline_reason"]
    end

    subgraph SVC["Local services"]
        SET["settings_state<br/>saved settings"]
        NIGHT["night_mode<br/>night_active"]
        PWR["display_power<br/>backlight"]
        ALERT["alert<br/>request chime"]
    end

    subgraph UI["UI: common/ui/ (one page per file)"]
        LV["lvgl core"]
        MAIN["main + main_actions"]
        SETT["settings"]
        SETUP["setup, wifi_list, wifi_password"]
        DBG["debug, debug_night,<br/>debug_network, debug_tunnel<br/>(debug_stub on host builds)"]
    end

    subgraph TEST["Test builds only"]
        SIM["connectivity_sim"]
        NSIM["night_sim"]
        PROBE["wireguard_probe"]
    end

    DEV --> HW & PLAT & DATA & SVC & UI
    DEV -. "wltdo-test-* only" .-> TEST
```

Package order matters in two places:

- `wireguard` must come after `connectivity`, because it overrides the tunnel layer that
  `connectivity` sets to "up".
- `debug_tunnel` comes last, because LVGL opens the first page it was given at boot, and
  that has to be `main_page`.

Host builds (ESPHome's host platform with an SDL window) come in two kinds:

- The desktop preview (`devices/preview-host.yaml`, `make preview`) uses the same UI, services
  and household rules (`household_core`), but swaps HA for `preview_mock.yaml`. Keyboard keys
  set our status, simulate outages and stand in for HA's two actions.
- The desk test neighbor (`devices/wltdo-test-desk-host.yaml`, `make host-run`) is a real test
  screen against the real HA: the real data layer and `household`, with
  `connectivity_host.yaml` (Wi-Fi and tunnel always up; only the HA layer is real),
  `wireguard_off` and no OTA. HA adds it at the Mac's LAN address, port 6053.

Both use `common/ui/debug_stub.yaml` as the debug page, because the device debug pages read the
Wi-Fi radio.

### 4.2 The board contract

Every board file provides the same ids. UI code uses nothing else from the hardware. A
board-only feature is a substitution such as `has_speaker`, never an id that only some boards
have.

```mermaid
classDiagram
    class Board {
        <<contract>>
        display main_display
        touchscreen main_touch
        light backlight (internal)
        script chime_play
        sub has_speaker
        sub screen_width / screen_height
        sub backlight_min_power
    }
    class Guition_4848S040 {
        ST7701S 480x480 RGB
        GT911 touch
        no speaker → chime_visual
    }
    class Waveshare_LCD_4B {
        ST7701 480x480, GT911
        ES8311 + NS4150B speaker
        chime_play = sound + chime_flash
        ES7210 microphones not set up
    }
    class HostSDL {
        SDL window 480x480
        mouse = touch
        backlight = dark overlay
        chime_visual
    }
    Board <|.. Guition_4848S040
    Board <|.. Waveshare_LCD_4B
    Board <|.. HostSDL
```

Boards without a speaker use `common/chime_visual.yaml` as their `chime_play`. It runs
`chime_flash` (`common/chime_flash.yaml`), which flashes the status card, or a screen overlay
when another page is showing. The Waveshare's `chime_play` runs the same `chime_flash` and plays
the chime sound (an embedded WAV, chosen by the board substitution `chime_sound`) at the Volume
setting; a chime while a sound is still playing only flashes. Its media player is
`internal: true`, so HA can't play anything on it. The board's ES7210 microphones are never set
up, and the ES8311 is used for output only.

The Waveshare's panel needs a few workarounds, all in its board file: the ST7701 init table
comes from Waveshare's ESP-IDF BSP (ESPHome's built-in one gives wrong colours), and two GPIO
outputs on the TCA9554 expander turn the panel's init lines back into outputs after the
expander's own setup (ESPHome issue #11748).

## 5. Runtime architecture on the device

A few hook scripts carry nearly all communication between modules. Each one has a single
owner that runs it, and any number of listeners that `!extend` it.

| Hook / entry point | Owner (who runs it) | Listeners |
|---|---|---|
| `household_changed` | `household_core` (taps, HA actions, settings, the 1 s tick) | `household_core` itself (copies the state to the UI globals, runs `dogs_changed`, saves to flash), `household` (publishes to HA, fires the request event) |
| `dogs_changed` | data layer (`dogs_touch` on our status), `household_changed`, `connectivity_core` | `main_refresh`, debug pages, `alert_check`, `display_power` (wake on change) |
| `settings_changed` | `settings_state` setters | `night_update`, settings page, `alert_check`, `display_power` |
| `night_changed` | `night_mode` | `display_power` (fade), `alert_check` (mute) |
| `wake_screen(reason)` | anyone | `display_power` only |
| `connectivity_read` / `connectivity_sim` | `connectivity_check` (every 1 s) | `connectivity`, `wireguard`, `wifi_setup`, `connectivity_sim` |
| `wifi_scan_finish` / `wifi_connect_done` | `wifi_setup_core` | setup / Wi-Fi pages |

```mermaid
flowchart LR
    subgraph Inputs
        HAIN["HA states<br/>(api)"]
        HW["Wi-Fi, WireGuard,<br/>API link"]
        TOUCH["Touch"]
        CLOCK["Clock<br/>ha_time / sntp_time"]
    end

    HAIN -- "our status" --> STATE["dogs_state<br/>globals"]
    HAIN -- "two API actions,<br/>settings" --> HH["household_core<br/>saved state, 1 s tick"]
    HW --> CONN["connectivity_check<br/>(1 s)"]
    CLOCK --> NIGHT["night_update<br/>(30 s)"]
    CLOCK --> HH
    TOUCH --> UIACT["main_actions,<br/>settings controls"]

    UIACT -- "hh_* scripts" --> HH
    HH -- household_changed --> STATE
    HH -- "household_changed<br/>(household.yaml)" --> HAOUT["HA: entities,<br/>request event"]
    STATE -- dogs_changed --> MAIN["main_refresh"]
    CONN -- dogs_changed --> MAIN
    STATE -- dogs_changed --> ALERT["alert_check"]
    CONN -- dogs_changed --> ALERT
    UIACT -- "settings_set*" --> SET["settings_state"]
    SET -- settings_changed --> NIGHT
    SET -- settings_changed --> ALERT
    NIGHT -- night_changed --> PWR["display_power"]
    NIGHT -- night_changed --> ALERT
    ALERT -- "wake_screen" --> PWR
    STATE -- "wake (by day)" --> PWR
    TOUCH -- "wake_screen(touch)" --> PWR
    ALERT -- chime_play --> BOARD["board<br/>chime_play"]
    PWR --> BL["backlight light"]
```

`main_refresh` sets every style and text on the main page. It is idempotent: it runs from
`dogs_changed` and from a 1-second interval for the clock and countdown, and it compares text
before setting it, so LVGL only redraws what changed.

## 6. The Home Assistant contract

`common/ha.yaml` names the one HA entity the screen reads and the one event it sends.
`common/household.yaml` (devices only) shows the screen's own state to HA. The rules behind
every state are in [state-diagrams.md](state-diagrams.md).

Read by the device (`internal: true`, not exposed back to HA):

| Import | Entity | Values |
|---|---|---|
| `neighbor_status` | `sensor.dogs_${env}_neighbor_status` | inside, possibly_out, out |

Shown to HA by the device (`w` = `wltdo_${env}_${neighbor}`, with HA's area prefix if the device
has an area):

| Entity | Type | Values |
|---|---|---|
| `sensor.w_neighbor_name` | text | the display name (`neighbor_name`) |
| `sensor.w_dogs` | text | inside, possibly_out, out |
| `sensor.w_back_in_at` | timestamp | end of the countdown; unknown when not out |
| `sensor.w_request_to_us` | text | none, sent, acknowledged |
| `sensor.w_request_to_us_at` | timestamp | when the neighbor asked; unknown when none |
| `sensor.w_our_request` | text | none, asked, acknowledged |
| `number.w_back_in_minutes`, `number.w_possibly_out_minutes`, `number.w_request_minutes`, `number.w_our_request_minutes` | number, config | minutes (1–60; possibly out 0–60). HA can set them; changes on the screen publish back. |

Everything else stays `internal: true`: chime, night, brightness, Wi-Fi, and the board's
`backlight` light, which only `display_power` drives.

API actions HA can call (`esphome.wltdo_${env}_${neighbor}_<action>`, no arguments):

| Action | Effect on the screen |
|---|---|
| `acknowledge_request` | `request_to_us` sent → acknowledged; ignored otherwise |
| `ask_bring_in` | `our_request` none → asked, only while the dogs are out or possibly out and the clock is valid; otherwise ignored and logged |

Sent by the device (`homeassistant.event`):

| Event | Sent when | Data |
|---|---|---|
| `esphome.dogs_${env}_request` | `request_to_us` changes (not for the value found at boot) | `neighbor` (slug), `name`, `state` (none / sent / acknowledged), `source: screen` |

### HA's side

HA finds screens by device, not by entity id: an ESPHome device with model `wltdo` (from the
project name `wonderslug.wltdo`) and the name "WLTDO <env> <neighbor>". Its sensors are matched
by name suffix. Per env (`p` = `dogs_live_` / `dogs_test_`):

| Item | Role |
|---|---|
| `sensor.p_screens` | Discovery. Attribute `screens`: slug, name, device_id, available, dogs (or `offline`), request_to_us(_at), our_request |
| `sensor.p_neighbor_requests` | Count of reachable screens whose request to us is sent or acknowledged; attribute `requests` |
| `sensor.p_neighbors_out` | Count of screens whose dogs are out or possibly out; attribute `neighbors` (every screen, for the page rows) |
| `script.p_ask_neighbor` (`neighbor`) | Calls `ask_bring_in` on one screen (slug checked against `[a-z0-9]+`) |
| `script.p_ack_requests` | On it: calls `acknowledge_request` on every reachable screen whose request is sent |
| `script.p_ask_neighbors_out` | Calls `script.p_ask_neighbor` for every reachable screen whose dogs are out or possibly out and that we haven't asked yet |
| `script.dogs_notify_phones` | The one list of phones (both env) |
| automation "Dogs p Screen Request Phones" | Notifies on `sent`, updates on `acknowledged`, clears when `sensor.p_neighbor_requests` reaches 0; On it / Back in buttons. Live also shows a new request on the living room TV. |
| Dogs page | `dogs_hh_*` button-card templates; one row per screen through auto-entities |
| `binary_sensor.p_our_dogs_tile`, `script.p_toggle_ours` | Our dogs as a tile on the Tessera wall screen in our house: Letting out / Back in, like the screen's right tile |
| `sensor.p_neighbor_dogs_tile` | The neighbor's dogs as a Tessera tile (the first screen in the list); a tap runs `script.p_ask_neighbors_out` |

These are pasted into HA by hand. The local copies (not in git) are in `docs/ha/`: the screens package
(`docs/ha/dogs_live_screens.yaml`,
`docs/ha/dogs_test_screens.yaml`), the two Tessera tiles, and for live
also the scripts, the automation, the trimmed "Dogs Live Lifecycle", "Dogs Live Tracking" and
the Dogs page view.
The sensors have to be a YAML package because HA's template helper UI has no attributes, and
the list attributes are what the page and scripts read. This repo does not otherwise create
anything in HA.

## 7. Data flow

### 7.1 HA to screen

HA pushes our status over the native API. The import updates `status_code` and runs
`dogs_touch`, which stamps `last_update` and runs `dogs_changed`. HA's two actions and a
settings change run the household scripts, which change the saved state and run
`household_changed`.

### 7.2 A tap: local state, HA follows

Letting out, Back in and On it change the screen's own state at once, online or not, and the
screen redraws straight away. HA sees the change through the entities when the link is up.
Ask also changes local state, but only while the link is up and HA's states are fresh.

```mermaid
sequenceDiagram
    autonumber
    actor N as Neighbor
    participant UI as main_actions
    participant HH as household_core
    participant MR as main_refresh
    participant HA as Home Assistant

    N->>UI: tap "Letting out"
    UI->>HH: hh_let_out
    HH->>HH: dogs = out, back_in_at = now + back_in_minutes (saved)
    HH->>MR: household_changed → dogs_changed
    MR-->>N: "YOUR DOGS · OUT", "Auto back in 14:59"
    Note over UI: taps on this tile are ignored for 1 s
    opt link up (now or later)
        HH-->>HA: sensor dogs = out, back_in_at
    end
    HH->>HH: tick: countdown ends → possibly_out → inside
```

### 7.3 A request from us to a neighbor

```mermaid
sequenceDiagram
    autonumber
    participant Us as HA Dogs page (us)
    participant HA as Home Assistant
    participant D as Screen
    actor N as Neighbor

    Us->>HA: Ask on the neighbor's row
    HA->>D: script.p_ask_neighbor → esphome.wltdo_env_slug_ask_bring_in
    D->>D: our_request = asked (only if dogs out or possibly out)
    D-->>HA: sensor our_request = asked (row: Asked · waiting)
    D->>D: alert_check: our_req 1, their dogs out, api_up, ha_fresh
    D-->>N: card "Bring yours in?" + chime every interval
    N->>D: tap On it (works offline)
    D-->>HA: our_request = acknowledged (row: Asked · they're on it)
    N->>D: tap Back in
    D->>D: dogs = inside, our_request = none
```

### 7.4 A request from a neighbor to us

```mermaid
sequenceDiagram
    autonumber
    actor N as Neighbor
    participant D as Screen
    participant HA as Home Assistant
    participant P as Our phones

    N->>D: tap Ask (link up, our status possibly_out or out)
    D->>D: request_to_us = sent
    D-->>HA: sensor request_to_us = sent
    D->>HA: event esphome.dogs_env_request (state sent, name)
    HA->>P: "Name asked you to bring the dogs in" (On it / Back in)
    P->>HA: On it
    HA->>D: script.p_ack_requests → acknowledge_request on each sent screen
    D->>HA: event (state acknowledged)
    HA->>P: notification updates to "On it"
    HA->>HA: Back in: our override inside → neighbor_status inside
    D->>D: tick: our status inside → request_to_us = none
    HA->>P: requests count 0 → notification removed
```

## 8. Connectivity and the offline screen

The screen depends on three layers in a row: Wi-Fi, then the WireGuard tunnel, then the HA API
connection. `connectivity_check` runs every second. It reads each layer, applies test
simulation if present, and works out two values:

- `api_up`: every layer is up right now. Ask and the alert need it; Letting out, Back in and
  On it don't.
- `offline_reason`: the first layer that is down (1 Wi-Fi, 2 tunnel, 3 HA), set only once the
  same failure has lasted `offline_delay` (30 s on devices, 3 s in the preview). Recovery is
  instant.

```mermaid
stateDiagram-v2
    [*] --> Checking: boot (every layer down)
    Checking --> Online: all layers up
    Checking --> Offline: a layer down for offline_delay
    Online --> Failing: a layer goes down
    Failing --> Online: back up before offline_delay
    Failing --> Offline: same layer still down after offline_delay
    Offline --> Offline: a different layer is now first down (follows at once)
    Offline --> Stale: all layers up
    Stale --> Online: HA re-sends states, or states_wait passes
    Stale --> Failing: a layer goes down

    note right of Stale
        ha_fresh is false, so the card shows
        "Checking…" and requests and the alert stay off
    end note
    note right of Offline
        card "No connection" with the failing
        layer, "Ask unavailable"; Your dogs
        and On it still work
    end note
```

| `offline_reason` | Card subtitle | Typical cause |
|---|---|---|
| 1 Wi-Fi | This screen isn't on your Wi-Fi. | Neighbor's router down, password changed |
| 2 tunnel | Can't reach next door's network. | Our internet or pfSense down, DNS stale |
| 3 HA | Next door's system isn't answering. | HA restarting, API not subscribed |

With no Wi-Fi network saved, `offline_reason` stays 0 and the setup page shows instead
([§10](#10-wi-fi-setup)).

The HA layer only counts API clients that subscribed to states, so an `esphome logs` session
does not make the screen look connected.

## 9. Secure link (WireGuard)

The screen sits on the neighbor's network, not ours. Home Assistant opens the API connection
to the screen's tunnel address, and the screen's replies go back through the tunnel.
The device never opens a connection into our LAN.

```mermaid
flowchart LR
    subgraph Screen["WLTDO screen"]
        WGD["WireGuard peer, one per screen<br/>10.8.10.2 live / 10.8.10.3 test bench<br/>allowed IPs: ha_ip/32, admin_ip/32"]
        API["ESPHome API :6053"]
    end
    subgraph pfSense
        WGR["WireGuard 10.8.10.1"]
        FW["Firewall<br/>default deny from tunnel"]
    end
    HA["Home Assistant"]
    MAC["Admin Mac"]

    WGD ---|"UDP, endpoint by DNS name"| WGR
    HA -- "API connect to 10.8.10.x:6053" --> WGR
    MAC -- "make ota / logs" --> WGR
    WGR --> WGD --> API
    WGR --- FW
```

Design points:

- Clock first. WireGuard needs a valid time, and HA's time only arrives through the
  tunnel. The tunnel therefore uses `sntp_time`.
- One peer per screen. Each screen has its own tunnel address, key pair, PSK and pfSense peer;
  a new screen takes the next free address.
- Fast dead-link detection. The tunnel layer is up when a session key is valid *and* the
  router was heard within 25 s. After 12 s of silence the device asks for a new handshake
  (`wireguard_link.h`). Without this, a dead peer would take up to 180 s to show. The usual
  30 s offline delay then applies.
- Split DNS after moves. While the link is down, the DNS cache is cleared every 30 s. The
  endpoint name resolves to pfSense's LAN address at home and to the public IP elsewhere, and
  lwIP would otherwise keep the stale answer for its TTL.
- No reboots. `reboot_timeout: 0s`. An outage on our side shows as "secure link" offline
  and never reboots the neighbor's screen.
- Bench mode. `make … WG=0` builds with `wireguard_off.yaml`. The tunnel layer is then
  always up, and OTA and logs go to `wltdo-<env>-<neighbor>.local`.
- Firewall probe (test builds only). Debug › Network › Tunnel › Probe network tries TCP
  connections through the tunnel to HA's web port, SSH, pfSense's UI and another LAN host.
  All should report blocked.

## 10. Wi-Fi setup

Live builds contain no SSID. The neighbor chooses a network on the screen, or uses a phone
on the open `WLTDO-Setup` hotspot (test: `WLTDO-Setup-Test`) and its captive portal.

```mermaid
stateDiagram-v2
    [*] --> NoNetwork: first boot, or after Forget
    NoNetwork: Setup page + hotspot up
    NoNetwork --> ChooseWifi: "Set up Wi-Fi on this screen"
    ChooseWifi: Choose Wi-Fi (scan list)
    ChooseWifi --> Password: locked network or hidden
    ChooseWifi --> Connecting: open network
    Password --> Connecting: Connect (8-63 chars)
    Connecting --> Saved: joined (save via wifi.configure)
    Connecting --> Password: failed, keeps typed password
    NoNetwork --> Saved: phone uses captive portal
    Saved: Main page, hotspot down
    Saved --> Fallback: saved network unreachable 1 min
    Fallback: Hotspot up again (still saved)
    Fallback --> Saved: reconnects
    Saved --> NoNetwork: Settings › Wi-Fi › Forget
```

Points worth knowing:

- `wifi_setup_core.yaml` is portable. It defines three hardware hooks (`wifi_hw_scan`,
  `wifi_hw_connect`, `wifi_hw_forget`), which `wifi_setup.yaml` fills on devices and the mock
  fills in the preview.
- `dogs_wifi::after_attempt` (`wifi_setup.h`) writes the saved-network record itself. In
  ESPHome 2026.11.0, `wifi.configure` can save to a preference key that boot never reads, and
  a failed first attempt "saves" an empty SSID.
- The API's 15-minute reboot timeout is disarmed while no network is saved, so the setup
  screen doesn't reboot mid-password. It is armed once HA has connected.
- Scans run only while the list is showing, at most once every 10 s. A scan takes the
  radio off-channel for 2–3 s.

## 11. Request alert and chime

The alert runs while we have asked and the neighbor's dogs are out or possibly out, with the
link up: `our_req == 1 && their_dogs != 0 && api_up && ha_fresh`. The "Bring yours in?" card
needs only the first two, since the request is local state, but the offline card covers it
while the screen is offline. The request stays open through possibly out, because we can ask a
neighbor whose dogs are possibly out.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Chiming: condition true
    Chiming --> Idle: On it, request expires, their dogs in, or any layer down
    Chiming --> Muted: chime off, or night without night_chime
    Muted --> Chiming: unmuted (chimes at once, restarts interval)
    Muted --> Idle: condition false

    note right of Chiming
        on start: wake_screen if wake_on_request,
        jump to main page, chime now then every
        interval (30 s to 5 min, or once),
        header pill "Chiming · interval"
    end note
    note right of Muted
        card and wake still happen,
        no chime_play, no pill
    end note
```

`chime_play` is the only board call. On the Guition it flashes the card 6 times; on the
Waveshare it also knocks through the speaker.

## 12. Display power and night mode

`display_power.yaml` is the only writer of the backlight. Brightness comes from the settings
(day and night levels, with a 5 % floor). Dimming uses LVGL's own idle tracking, with the
"Dim after" setting read on every check.

```mermaid
stateDiagram-v2
    [*] --> Capped: boot
    Capped: Capped at the dimmer level until night_ready
    Capped --> Active: time synced (or night_wait passes)

    Active: Active (day or night level)
    Dimmed: Dimmed, 25 percent of active, floor 5 percent, touch-catcher overlay on top

    Active --> Dimmed: no touch for Dim after
    Dimmed --> Active: touch (that tap only wakes)
    Dimmed --> Active: request alert (wake_on_request)
    Dimmed --> Active: status or request change (daytime only)
    Active --> Active: night_changed (fade to new level)
    Dimmed --> Dimmed: night_changed (fade, stay dimmed)
```

- First touch only wakes. While dimmed, a transparent object on LVGL's top layer catches
  the touch. It stays until the finger lifts, so the release can't click a button underneath.
- Night mode (`night_mode.yaml`): `night_active` is true when night is enabled and the
  local time is inside the window, which may cross midnight. It is recalculated every 30 s,
  on time sync, and on any settings change. Night uses the night brightness, mutes the chime
  unless `night_chime` is on, and stops status changes from waking the screen.
- Never bright at night after a reboot. Until the clock has synced, the level is capped at
  the dimmer of the two brightness settings. The one exception is the setup page, which needs
  to be readable.
- The offline screen does not wake the display.

## 13. Pages and navigation

One file per page in `common/ui/`. The main page is first, so LVGL boots on it.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Main
    Main --> Settings: sliders button
    Settings --> Main: Back, 2 min idle, or alert starts
    Settings --> ChooseWifi: Wi-Fi › Choose
    Settings --> Setup: Wi-Fi › Forget (confirm)

    Main --> Setup: no network saved
    Setup --> Main: network saved and connected
    Setup --> ChooseWifi: set up on this screen
    ChooseWifi --> WifiPassword: locked or hidden network
    WifiPassword --> ChooseWifi: Back
    ChooseWifi --> Main: connected
    WifiPassword --> Main: connected

    Main --> Debug: long-press clock
    Debug --> DebugNight: Night
    Debug --> DebugNetwork: Network
    DebugNetwork --> DebugTunnel: Tunnel (has_wireguard only)
    Debug --> Main: Back
```

| Page | File | Notes |
|---|---|---|
| Main | `main.yaml`, `main_actions.yaml` | Header, status card, two tiles, footer |
| Settings | `settings.yaml` | Tabs: Alerts, Night, Screen, Dogs, Wi-Fi |
| Setup | `setup.yaml` | "Let's get connected"; `wifi_route` switches to it every second |
| Choose Wi-Fi | `wifi_list.yaml` | Up to 12 networks, strongest per SSID, built in C++ |
| Wi-Fi password | `wifi_password.yaml` | Own C++ keyboard; also the two-step hidden network entry |
| Debug | `debug*.yaml` | Raw values; Night, Network, Tunnel; test-build extras. Host builds use `debug_stub.yaml` (Night and Back only) |

Main page states (rendered by `make shots`):

| Inside | Possibly | Asked · waiting | Offline (Wi-Fi) |
|---|---|---|---|
| <img src="screens/main-inside.png" width="180"> | <img src="screens/main-possibly.png" width="180"> | <img src="screens/main-asked-waiting.png" width="180"> | <img src="screens/main-offline-wifi.png" width="180"> |

## 14. Local settings

The neighbor sets these on the screen, and they are saved on the device
(`restore_value`). They are not HA entities.

| Setting | Default | Used by |
|---|---|---|
| `chime_enabled`, `chime_every_idx` (30 s … 5 min, once), `chime_volume` | on, 1 min, 70 | alert, board |
| `night_chime`, `wake_on_request` | off, on | alert |
| `night_enabled`, `night_start_idx` (8–11 PM), `night_end_idx` (5–8 AM) | on, 10 PM, 6 AM | night_mode |
| `day_brightness`, `night_brightness` | 80, 15 | display_power |
| `dim_after_idx` (30 s … 5 min, never) | 1 min | display_power |

Every change runs `settings_changed`, then forces a flash write 2 s later, so a power cut soon
after a change doesn't lose it.

The household timings are also saved on the device (`household_core.yaml`), but they are HA
config entities too ([§6](#6-the-home-assistant-contract)), so HA can read and set them:

| Setting | Default live / test | Range | Set on the screen |
|---|---|---|---|
| `hh_back_in_min` (auto back in) | 15 / 10 | 1–60 | Settings › Dogs (10, 15, 20, 30, 45, 60) |
| `hh_possibly_min` (possibly out after auto back in) | 5 / 5 | 0–60 | — |
| `hh_request_min` (their request to us expires) | 20 / 2 | 1–60 | — |
| `hh_our_request_min` (our request expires) | 20 / 2 | 1–60 | — |

The defaults are substitutions in each device file. The Dogs tab changes the value at once and
saves it. A value set from HA that isn't one of the tab's steps moves to the next step in the
direction pressed; below 10, "-" leaves it where it is.

## 15. Build variants and environments

```mermaid
flowchart LR
    subgraph Live["wltdo-live-waveshare"]
        L1["env live · neighbor · 10.8.10.2"]
        L2["no SSID, WLTDO-Setup"]
        L3["no simulation, no probe"]
    end
    subgraph Test["wltdo-test-bench-guition / -waveshare"]
        T1["env test · Bench Test · 10.8.10.3"]
        T2["wifi_preset none or secrets<br/>WLTDO-Setup-Test"]
        T3["connectivity_sim, night_sim,<br/>wireguard_probe"]
    end
    subgraph Desk["wltdo-test-desk-host"]
        K1["host + SDL, env test · Desk Test"]
        K2["real HA on the LAN, no tunnel,<br/>connectivity_host, no OTA"]
    end
    subgraph Preview["preview-host"]
        P1["host + SDL, env test"]
        P2["preview_mock instead of HA,<br/>Wi-Fi, tunnel"]
        P3["make shots → docs/screens"]
    end
```

| | live | test bench | test desk | preview |
|---|---|---|---|---|
| Device name | `wltdo-live-<neighbor>` | `wltdo-test-bench` | `wltdo-test-desk` | `wltdo-preview` |
| HA-owned entities / events | `dogs_live_*` | `dogs_test_*` | `dogs_test_*` | none (mock) |
| Screen entities | `wltdo_live_<neighbor>_*` | `wltdo_test_bench_*` (area prefix `whole_house_`) | `wltdo_test_desk_*` | none |
| Tunnel address | 10.8.10.2 | 10.8.10.3 | none (LAN) | none (pills shown) |
| Failure simulation, night offset, probe | no | yes | night offset only | keyboard keys |
| `offline_delay` | 30 s | 30 s | 30 s | 3 s |
| `WG=0` bench build | yes | yes | n/a | n/a |

The live screen is a Waveshare ESP32-S3-Touch-LCD-4B
(`devices/wltdo-live-waveshare.yaml`). The Guition file
`devices/wltdo-live-guition.yaml` is kept; both have the same ESPHome name
(`wltdo-live-<neighbor>`), so flash only one. Both live files are build-only until the live
cut-over: flashed before the live HA side exists, the screen and phones would lose requests
(see the warning at the top of each file).

The two bench device files (Guition, Waveshare) also share a name, `wltdo-test-bench`, so only
one should run at a time. The desk screen is a second test neighbor and runs alongside the bench.

## 16. Development and test workflow

```mermaid
flowchart LR
    MOCK["docs/mockups/*.png<br/>(design)"] --> CMP
    CODE["common/ui/*.yaml"] --> PREV["make preview<br/>SDL window, mock HA"]
    CODE --> SHOTS["make shots"] --> SCR["docs/screens/*.png"] --> CMP["scripts/compare.py<br/>scripts/bboxes.py"]
    CODE --> BUILD["make build"] --> FLASH["make flash (USB)<br/>make ota (tunnel)"] --> DEVICE["Test device"]
    CODE --> HOSTRUN["make host-run<br/>desk test neighbor"] --> DEVICE
    RULES["common/household.h"] --> UNIT["make test<br/>(plain c++)"]
    DEVICE --> STEPS["scripts/test-step*.sh<br/>guided checks"]
    HACLI["scripts/ha<br/>get, set, event, traces"] --> STEPS
```

- CLI only. Use `make build|flash|ota|logs DEVICE=…`; the ESPHome Builder is not used.
  ESPHome is pinned in `requirements.txt` and installed in `.venv`.
- Preview first. Most UI work happens in `make preview`, which runs real LVGL output at
  RGB565. Keys simulate HA states, outages, night and Wi-Fi.
- Pixel checks. `make shots` renders every state. `compare.py` puts mockup, preview and an
  amplified diff side by side, and `bboxes.py` compares ink bounds per region.
- Rules first. `make test` compiles `tests/household_test.cpp` against `common/household.h`
  with plain c++, no ESPHome needed.
- On-device checks. `scripts/test-step1.sh` … `test-step10.sh` walk through each feature
  against the bench screen and HA, and `scripts/test-step-audio.sh` checks the Waveshare's
  chime sound and volume. They use `scripts/ha` to read the screen's entities, set
  HA states and settings, call the screen's two actions, and read the device log. The bench
  screen's entity names are in one place, `scripts/lib/bench.sh`.
- Two neighbors. `make host-run DEVICE=wltdo-test-desk-host` runs a second test screen in a
  window against the real HA, so the multi-neighbor HA side can be tested without a second
  board.

## 17. Security

The full review with fixes is kept locally (`docs/security-review.md`, not in git). What the screen shares,
written for its owner, is [screen-owner-privacy-and-security.md](screen-owner-privacy-and-security.md).

| Concern | Design response |
|---|---|
| Screen on an untrusted network | All HA traffic goes through WireGuard with a pre-shared key. API traffic is also encrypted (`api_encryption_key`). |
| Screen as a way into our LAN | The device's allowed IPs are only `ha_ip/32` and `admin_ip/32`. pfSense default-denies traffic from the tunnel, and the test-build probe checks this. |
| Device acting on HA | No HA actions permission. The device can only fire `esphome.dogs_${env}_request`, which our phone automation reads, and publish its own entities. |
| HA acting on the device | HA can read the household state and the four timings, set the four timings (clamped on the device), and call exactly two actions, `acknowledge_request` and `ask_bring_in`. The screen applies its own rules and ignores an action that doesn't fit its state, so HA can't put it into a state that makes no sense. |
| OTA | Password-protected (`ota_password`), reachable through the tunnel from the admin Mac. |
| Open setup hotspot | While the hotspot is up (no network saved, or the saved one unreachable for 1 min), anyone in range can change the screen's Wi-Fi and upload firmware through the captive portal's `/update` form without a password. This is an accepted risk for now; see the README. |
| Secrets | `secrets.yaml` and `.env` are gitignored, and so is `.ha-backup/` (local copies of HA config). `devices/secrets.yaml` is a symlink to the root file. |
| Waveshare microphones | Never set up. The ES8311 is used for output only, and the media player is `internal: true`, so HA can't play sounds on the screen. |

## 18. Known limits and open work

- Waveshare ESP32-S3-Touch-LCD-4B: the AXP2101 PMIC is left at its power-on defaults
  (no ESPHome component), and the sound is picked at build time (`chime_sound`), not on the
  screen. The amp runs from 3.3 V, so the chime is about 0.5 W at most. The lowest backlight
  duty (`backlight_min_power`) is not checked on this panel yet.
- No per-dog tracking. HA's status treats both dogs as one. A dog out of camera view can be
  missed. On live an inside sighting counts only with 2 dogs inside and the door closed, so
  when only one dog was let out, seeing the other inside doesn't end it; Back in or the auto
  back in does ([state-diagrams.md](state-diagrams.md#1-our-dogs--sensorp_status)).
- After a reboot the screen keeps its household state (saved), but our status is unknown
  until HA re-sends it, so the card shows "Checking…". Countdowns and expiries wait until the
  clock is valid.
- A request event sent while the link is down is not replayed. Ask needs the link, so only an
  acknowledgement or a clear can be missed; HA still reads the current state from the
  entities.
- HA discovery of a NEW screen can lag by up to a minute (the list re-renders every minute,
  `now()` in the template). A screen already listed stays listed through a reload or reconnect
  (offline meanwhile) and updates as soon as its sensors return.
- An offline screen drops out of `sensor.p_neighbor_requests`. If that takes the count to 0,
  the phone notification is removed and not re-sent when the screen comes back. On it can't
  reach an offline screen; its request expires there.
- Live is not cut over yet. The live screen is a new Waveshare that has never been flashed or
  adopted in HA; don't flash it before the cut-over. The live HA side (package, tiles, scripts,
  automation, Dogs page) is written and copied in `docs/ha/` but not in HA yet, and the old
  live helpers are still there. The steps are the
  [live cut-over checklist](state-diagrams.md#live-cut-over-checklist).
- The WireGuard component in ESPHome 2026.11.0 has no byte counters, so the Tunnel debug
  page can't show traffic.
