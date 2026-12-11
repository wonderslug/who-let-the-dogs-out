# Security review: WLTDO screen

Reviewed 2026-12-11 against `main` at `480a909`, ESPHome 2026.11.0. Updated 2026-12-11 for the
screen-owned neighbor state (several screens; HA reads each screen's state and calls two
actions). Scope: the firmware in this
repo, the build and dev scripts, and the trust boundary with Home Assistant and pfSense as the
code describes it. HA automations and pfSense rules are not in the repo, so findings that depend
on them are marked "verify".

The neighbor-facing summary is [screen-owner-privacy-and-security.md](screen-owner-privacy-and-security.md).
Update it when any finding below changes what the screen sends or exposes.

## Threat model

The screen lives on someone else's network, in someone else's house. The assets, roughly in
order of what a loss would cost:

1. The neighbor's Wi-Fi password and their LAN, which a compromised screen sits inside.
2. Our network. The WireGuard key and PSK give a peer on our pfSense.
3. The integrity of the dog and request states, in HA and on each screen, plus the API key and
   OTA password, which control the screens.
4. Privacy: the neighbor's activity, our public address.

The attackers considered are someone in Wi-Fi range of the neighbor's house, someone with brief
physical access to the screen (a visitor), someone on the neighbor's LAN, and someone who gets
the test device or a build artifact.

```mermaid
flowchart LR
    subgraph Radio["In Wi-Fi range"]
        A1(["Passer-by"])
    end
    subgraph NLAN["Neighbor's LAN"]
        A2(["Other LAN device"])
        S["Screen<br/>API 6053, OTA 3232, mDNS"]
    end
    subgraph Phys["Physical access"]
        A3(["Visitor / thief"])
    end
    subgraph Ours["Our network"]
        PF["pfSense"]
        HA["Home Assistant"]
    end
    A1 -- "deauth → open hotspot → /update" --> S
    A3 -- "touch Forget, USB flash read" --> S
    A2 -- "API / OTA with leaked keys" --> S
    S -- "WireGuard key" --> PF --> HA
```

## Findings

| ID | Severity | Finding |
|---|---|---|
| [S1](#s1-open-setup-hotspot-accepts-firmware-uploads) | High | Open setup hotspot accepts firmware uploads, and an attacker in range can force it up |
| [S2](#s2-touch-coordinates-in-the-log-reveal-the-wi-fi-password) | Medium | Touch coordinates in the log reveal the Wi-Fi password typed on screen |
| [S3](#s3-test-and-live-share-the-api-key-and-ota-password) | Medium | Test and live share the API key and OTA password |
| [S4](#s4-every-secret-is-readable-from-flash) | Medium | Every secret is readable from flash with physical access |
| [S5](#s5-api-ota-and-mdns-are-open-on-the-neighbors-lan) | Low | API, OTA and mDNS are open on the neighbor's LAN as well as the tunnel |
| [S6](#s6-the-backlight-was-an-ha-entity) | Low (fixed) | The backlight was an HA entity: activity history and remote control |
| [S7](#s7-live-debug-pages-show-our-endpoint-to-anyone-at-the-screen) | Low | Live debug pages show our endpoint to anyone at the screen |
| [S8](#s8-ha-trusts-any-device-that-looks-like-a-screen) | Low (verify) | HA trusts any adopted ESPHome device that looks like a screen or fires the request event |
| [S9](#s9-the-live-peers-firewall-rules-are-never-tested) | Low (verify) | The live peer's pfSense rules are never tested |
| [S10](#s10-local-secret-files-are-world-readable) | Low | `secrets.yaml` and `.env` are world-readable on the Mac; the HA token is broad |
| [S11](#s11-time-spoofing-can-stall-the-tunnel) | Info | Spoofed NTP can stall the tunnel |
| [S12](#s12-build-artifacts-contain-every-secret) | Info | Build artifacts contain every secret in clear |

### S1. Open setup hotspot accepts firmware uploads

Severity: high. Files: `common/wifi_setup.yaml` (`wifi: ap:`, `ap_timeout: 1min`,
`captive_portal:`), `common/ui/settings.yaml` (Forget).

The hotspot has no password. In ESPHome 2026.11.0, `captive_portal` always loads
`web_server_base` and `ota.web_server` (`AUTO_LOAD` in
`esphome/components/captive_portal/__init__.py`). There is no option to turn the upload form
off, and it takes firmware at `/update` with no password while the portal is up. The README
already notes this. What it misses is that an attacker can bring the hotspot up whenever they
like:

1. They send Wi-Fi deauthentication frames at the screen. On WPA2 without Protected Management
   Frames this needs no credentials. After `ap_timeout` (1 min) without the saved network, the
   hotspot comes up.
2. Or a visitor taps Settings › Wi-Fi › Forget, which starts the hotspot at once.
3. They join `WLTDO-Setup` and upload their own firmware.

```mermaid
sequenceDiagram
    actor X as Attacker in range
    participant S as Screen
    participant N as Neighbor's router
    X->>S: deauth frames (no PMF)
    S--xN: can't reconnect
    Note over S: 1 min later
    S->>S: open hotspot WLTDO-Setup + captive portal
    X->>S: join hotspot, POST /update (no password)
    S->>S: reboot into attacker firmware
    S->>S: read old app partition + NVS
    Note over S: WG key + PSK, API key, OTA password,<br/>neighbor's Wi-Fi password
    S->>N: rejoins neighbor's Wi-Fi as a hostile device
```

The malicious firmware can read the previous OTA partition and NVS, so it gets the WireGuard
private key and PSK, the API key, the OTA password (shared with test, see S3) and the
neighbor's Wi-Fi password. It can then sit on the neighbor's LAN, and peer with our pfSense as
the screen.

Fix, in order of preference:

1. Drop `captive_portal` from device builds, and drop the `ap:` block with it. On-screen setup
   (setup page, scan list, keyboard) already covers first-time setup, so the phone path is a
   convenience. Update the setup page's steps, the README "Setup hotspot" section and the
   neighbor's guide.
2. If the phone path must stay: give the AP a WPA2 password generated per device, store it in
   `restore_value` and show it only on the setup page, so joining needs a look at the screen.
   Bring the AP up only while no network is saved. ESPHome's fallback can't be switched off
   through `ap_timeout`, so this needs runtime control of the AP. This still leaves the
   unauthenticated `/update` for anyone who can read the screen.
3. Either way, ask the neighbor to turn on PMF (802.11w) on their router. It blocks the
   deauthentication step.

### S2. Touch coordinates in the log reveal the Wi-Fi password

Severity: medium. File: `boards/guition-4848s040.yaml` (`touchscreen: on_touch:` logs
`touch x=%d y=%d` at DEBUG).

The on-screen keyboard (`common/ui/wifi_password.yaml`, `wifi_kb_build`) has fixed key
positions. Anyone who sees the log while the neighbor types a password can rebuild it from the
coordinates. That includes a USB serial reader, `make logs` through the tunnel, or HA if its
ESPHome "subscribe to logs" option is on. Our own code never logs the password itself.

Fix: remove the `on_touch` log line, or skip it while `wifi_password_page` is showing. Also set
`logger: level: INFO` in live device files.

### S3. Test and live share the API key and OTA password

Severity: medium. File: `common/base.yaml` (`!secret api_encryption_key`,
`!secret ota_password`).

The test device gets much rougher handling than live: `WG=0` bench builds on our LAN,
`wifi_preset: secrets`, test-only debug features, and the same open hotspot (S1). If any of
that leaks its secrets, the attacker also has the live screen's API key and OTA password. With
those, a device on the neighbor's LAN can control the live screen over the API (S5) or flash it
over OTA. Every screen shares them too, so one neighbor's screen leaking its secrets exposes
every other neighbor's.

Fix: make them per screen (`api_encryption_key_${env}_${neighbor}`,
`ota_password_${env}_${neighbor}`), or at least per environment, the same pattern as
`wg_private_key_<env>`. Rotate the live values when switching; HA picks up a new
API key when the device entry is reconfigured.

### S4. Every secret is readable from flash

Severity: medium. Files: `boards/guition-4848s040.yaml` (no flash encryption or secure boot in
`sdkconfig_options`).

Anyone holding the screen and a USB cable can read the flash. That gives them the WireGuard
key and PSK, the API key, the OTA password and the neighbor's Wi-Fi password (NVS,
`SavedWifiSettings`). Without secure boot, the screen also runs any firmware written to it.

Fix:

1. Write a revocation runbook now: disable the peer on pfSense, generate new keys
   (`keys/`), rotate the API key and OTA password, and tell the neighbor to change their Wi-Fi
   password. Link it from the README.
2. Consider ESP32-S3 flash encryption (release mode) and Secure Boot v2. Both burn eFuses and
   can't be undone, and they change how USB flashing works. Try them on a spare board first.
   Together with S1 and S3, this closes the "steal the keys" path.

### S5. API, OTA and mDNS are open on the neighbor's LAN

Severity: low. Files: `common/base.yaml` (`api:`, `ota:`), no `mdns:` block.

The API (6053) and OTA (3232) listen on every interface, not only the tunnel. mDNS advertises
the device name (`wltdo-live-<neighbor>`), the project name and version to the neighbor's LAN. Both services need the key or
password, so this matters mainly in combination with S3 or S4. mDNS isn't needed on WireGuard
builds: `wifi: use_address` is the tunnel IP and HA connects by address.

Fix: add `mdns: disabled: true` when `has_wireguard` is "true" (leave it on for `WG=0` bench
builds, which use `wltdo-<env>-<neighbor>.local`). ESPHome has no per-interface bind for the API or OTA, so
S3 is the real mitigation for those ports.

### S6. The backlight was an HA entity

Severity: low (privacy). Files: `boards/guition-4848s040.yaml`, `boards/host-sdl.yaml`,
`boards/waveshare-s3-touch-lcd-4b.yaml` (`light: … name: Backlight`).

The board's `backlight` light had a `name` and no `internal: true`, so it was exposed to HA.
HA recorded its state, so the history showed every wake and dim: when someone touched the
neighbor's screen and when their night mode started. Anyone with HA access, an automation or a voice assistant could
also turn the screen off, bypassing `display_power.yaml`, which the project rules say is
the only owner of the backlight.

Fix: `internal: true` on the backlight light in all three board files. Then remove the
leftover entity in HA by hand (this repo does not change HA).

Status: fixed in the board files (2026-12-11). The leftover `light.*_backlight` entity in HA
still has to be removed by hand once the new firmware is on each screen.

### S7. Live debug pages show our endpoint to anyone at the screen

Severity: low. Files: `common/ui/debug.yaml`, `common/ui/debug_tunnel.yaml`, included by
`devices/wltdo-live-1807pasadena-guition.yaml`.

Long-pressing the clock opens the debug pages in live builds. The Tunnel page shows our
WireGuard endpoint name and the router's public address. Anyone visiting the neighbor learns
where our router is.

Fix: in live builds, mask the endpoint and outer address on the Tunnel page, or drop
`debug_tunnel` from the live device file and keep it for test builds.

### S8. HA trusts any device that looks like a screen

Severity: low, verify. Partly outside this repo: the HA package, scripts and automation
(the package is copied in [ha/dogs_test_screens.yaml](ha/dogs_test_screens.yaml)).

HA lists as a screen any ESPHome device with model `wltdo` and a name "WLTDO <env> <slug>",
and its phone automation accepts `esphome.dogs_${env}_request` from any device. Another
ESPHome device adopted in our HA, or a compromised screen, could therefore show up as a
neighbor or send fake requests, which reach our phones with a made-up name. It can't change
another screen's state: each screen's state comes from its own entities, and HA calls only
that screen's two actions. The exposure is limited to devices we adopt ourselves.

Verify: only adopt screens we flashed, and confirm "Allow the device to perform Home Assistant
actions" is still off for every screen. Optionally, have the automation check the event's
`device_id` against the screens in `sensor.p_screens`.

### S9. The live peer's firewall rules are never tested

Severity: low, verify. Files: `common/wireguard_probe.yaml` (test builds only).

The firewall probe only runs on the test peer (10.8.10.3). Nothing checks that the live peer
(10.8.10.2) has the same default-deny rules on pfSense.

Verify: make sure the rules on the tunnel interface are written for the whole 10.8.10.0/24, or
match the live address explicitly. Recheck the rules after any change to the tunnel interface.

### S10. Local secret files are world-readable

Severity: low. Files: `secrets.yaml`, `.env` (both mode 644). `keys/` is already 600.

The HA token in `.env` is a long-lived token for the account that created it, usually an
admin.

Fix: `chmod 600 secrets.yaml .env`. Issue the token from a dedicated non-admin HA user. The
scripts only read states, set helpers and the screens' numbers, call scripts and the screens'
two actions, and fire events.

### S11. Time spoofing can stall the tunnel

Severity: info. Files: `common/base.yaml` (`sntp` with ESPHome's default pool.ntp.org servers),
`common/wireguard.yaml` (`time_id: sntp_time`).

SNTP runs unauthenticated over the neighbor's network. If an attacker there sets the clock
forward, the device's handshakes carry future timestamps. WireGuard's replay protection then
makes pfSense reject the real handshakes that come later, until real time catches up. It only
causes an outage (shown as "secure link" offline), and night mode may switch at the wrong
time. Accepting it is reasonable.

### S12. Build artifacts contain every secret

Severity: info. Paths: `devices/.esphome/build/` (generated `main.cpp`, firmware `.bin`).

The generated source and binaries hold every key in clear. They're gitignored. Don't attach
them to issues or share them, and delete the build directory (`make clean`) before handing a
machine over.

## Checked and fine

- Git history: no secrets were ever committed. Only `secrets.example.yaml`, `.env.example` and
  `wifi_preset_secrets.yaml` (which uses `!secret`) appear.
- `.gitignore` covers `secrets.yaml`, `.env`, `keys/` and `devices/secrets.yaml`, and `keys/*`
  is mode 600.
- No code logs a Wi-Fi password. `wifi_setup_core.yaml` logs only "password" or "open", and
  clears `wifi_try_pw` after an attempt.
- Scan results and local settings (chime, night, brightness, Wi-Fi) never leave the device.
  Every HA import is `internal: true`. What the screen does expose is on purpose
  (`common/household.yaml`): the household state (dogs, countdown end, both requests, the
  display name) and the four timings.
- WireGuard allowed IPs are only `ha_ip/32` and `admin_ip/32` on live builds, and lwIP does not
  forward between interfaces, so the tunnel can't be used to reach the neighbor's LAN.
- The device never opens connections into our LAN. HA connects in; the test probe binds to the
  tunnel address.
- The API uses Noise encryption and OTA has a 96-bit random password (`make keys`).
- No `web_server` outside the captive portal.
- What HA can do to a screen is narrow: read the household state and the four timings, set the
  four timings (clamped to 1–60 minutes, possibly out 0–60), and call exactly two API actions,
  `acknowledge_request` and `ask_bring_in`. Both check the screen's own state and are ignored
  (and logged) when they don't fit, so HA can't, for example, ask a neighbor whose dogs are
  inside. The screen still needs no "allow device to perform HA actions": it only fires
  `esphome.dogs_${env}_request` with `homeassistant.event`.

## Suggested order

1. S1, then S2 (both are small YAML changes with a large effect), then S3 with a key rotation.
2. S5, at the same time as the next live OTA, which also ships the S6 fix. Then remove the
   leftover backlight entity in HA.
3. Verify S8 and S9 in HA and pfSense, and fix S10 locally.
4. Write the S4 runbook. Decide on flash encryption and secure boot after testing on a spare
   board.
5. S7 when the debug pages are next touched.
