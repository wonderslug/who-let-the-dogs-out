# Screen-owned neighbor state (multiple neighbors) — design

## Intent

Today each neighbor's side (their dogs, the auto back in timer, requests in both directions, and
the timing settings) lives in Home Assistant helpers named `dogs_${env}_*`. A second neighbor
would need a full second set of helpers and automations.

We want more neighbors, each with the same screen and their own dogs. Each screen becomes the
owner of its household's state and settings, exposed as entities of that ESPHome device. HA
discovers them per device. HA automations and the Dogs page become generic, so adding a
neighbor means flashing a screen and adding a WireGuard peer, with nothing to build in HA per
neighbor.

## What the user decided

- Every neighbor gets the same screen for their own dogs.
- A screen shows only our side: our dogs' status and our requests to that screen. HA sees every
  neighbor.
- Any neighbor can ask us to bring ours in. HA mostly cares that someone is asking, not who.
  The notification includes the neighbor's name.
- We can ask any neighbor whose dogs are out or possibly out, one screen at a time.
- Neighbor dog state moves onto each screen. HA automations become generic.
- Offline: "Letting out" and "Back in" keep working, the countdown runs on the device, and HA
  catches up when the link returns. Ask stays blocked offline. The status card keeps today's
  "No connection" / "Checking…" rules.
- One "On it" on our side acknowledges every open request. Bringing ours in clears all of them.
  Each request expires on its own screen.
- Approach: option 1 (below). The HA side is part of this design.
- The builder makes the HA changes directly through the HA connection. This is a one-off
  exception to CLAUDE.md's "Do not create anything in Home Assistant", for this work only.
  Before removing anything, read HA for every other consumer of the old helpers and sensors.
- Live neighbor: slug `1807pasadena`, display name "Megan & Josh". The live device is
  `wltdo-live-1807pasadena`, and its entities are `wltdo_live_1807pasadena_*`. Test neighbors'
  slugs and names are the builder's call.
- Second test screen: the desktop (host/SDL) build, run as a real test neighbor against HA,
  with WireGuard off (`WG=0`); HA reaches it on the LAN.
- Notifications go to the same people as today's `script.dogs_test_notify_phones`, for both
  env. The recipient list will change later; keep it in one place.

## Goals, non-goals, anti-goals

- Goals:
  - The screen is the single authority for its household's state.
  - HA works with any number of screens without per-neighbor helpers.
  - Neighbor names appear in notifications.
  - The neighbor's own dog buttons work offline.
- Non-goals:
  - Neighbors seeing each other. Each screen sees only us.
  - Exposing chime, night or brightness to HA. Those stay local and hidden, as today.
  - Per-dog tracking.
  - Our own dog logic: `sensor.p_status` and `sensor.p_neighbor_status` stay in HA unchanged.
- Anti-goals (a failure even if it works):
  - HA able to put a screen into a state that makes no sense, such as asking while the dogs are
    inside.
  - Rules split between HA and the device again.
  - Live and test drifting apart.
  - A screen losing "out" or its countdown across a reboot.

## Approaches

1. **Read-only state entities plus two API actions (picked).**
   - The device publishes its state as read-only entities.
   - HA can call only `acknowledge_request` and `ask_bring_in`, as ESPHome API actions.
   - The device makes every state change itself and rejects actions that don't fit the current
     state.
   - Picked because it keeps one owner per concern, and because what HA can do to a screen is
     exactly two named actions.
2. **Writable select entities.** HA sets `our_request` / `request_to_us` directly. Rejected: HA
   could set any value, and the transition rules would end up partly in HA again.
3. **Keep events and HA helpers.** Rejected: this is the per-neighbor helper set we're trying to
   remove.

## Identity and naming

- Each device file sets two new substitutions:
  - `neighbor`: a slug of `[a-z0-9]` only, for example `smith`. No `_`, so id patterns stay
    unambiguous.
  - `neighbor_name`: a display name, for example `Smiths`.
- The device name becomes `wltdo-${env}-${neighbor}`. The friendly name is
  `WLTDO ${env} ${neighbor}`, because ESPHome builds HA entity ids from the friendly name.
  *(Builder's call.)*
- Device-owned entities follow ESPHome's naming, `<domain>.wltdo_${env}_${neighbor}_<entity>`.
- HA gets the display name from a `neighbor_name` text sensor, read for the Dogs page rows and
  the card. *(Builder's call.)*
  This changes the CLAUDE.md rule "every HA entity is `dogs_${env}_*`". The new rule:
  - entities HA owns stay `dogs_${env}_*`;
  - entities the screen owns are `wltdo_${env}_${neighbor}_*`.
- Each screen needs its own WireGuard peer: tunnel address, keys, and a pfSense peer. Live is
  10.8.10.2 and test is 10.8.10.3; new screens take the next free addresses. Allowed IPs stay
  `ha_ip/32` and `admin_ip/32`.

## Device side

### State the device owns (saved across reboots)

| State | Values | Replaces (HA) |
|---|---|---|
| `dogs` | inside, possibly_out, out | `input_boolean.p_neighbor_out`, `timer.p_neighbor_out`, `sensor.p_neighbor_dogs` |
| `back_in_at` | epoch, 0 when not counting down | timer `finishes_at` |
| `possibly_out_until` | epoch, 0 when not possibly out | timer-finished timestamp logic |
| `request_to_us` | none, sent, acknowledged | `input_select.p_neighbor_request`, `timer.p_neighbor_request` |
| `request_to_us_at` | epoch | — |
| `our_request` | none, asked, acknowledged | `input_select.p_our_request` |
| `our_request_at` | epoch | — |

These use `restore_value` and the same 2 s flash sync as the settings. The countdown and expiry
compare against the device clock (`ha_time`, falling back to `sntp_time`).

### Rules (moved from state-diagrams.md §2–4, now on the device)

- Dogs:
  - Letting out → `out`, with `back_in_at = now + back_in_minutes`.
  - Back in → `inside`.
  - Countdown ends → `possibly_out` until `possibly_out_minutes` pass, then `inside`.
  - Letting out during `possibly_out` → `out`.
  - All of these work with or without the link.
- Request to us:
  - Ask → `sent`. Only allowed while `api_up`, `ha_fresh`, and our status (`neighbor_status`)
    is possibly_out or out. This is unchanged from today.
  - `acknowledge_request` action → `acknowledged`.
  - Cleared to `none` when our status becomes inside, or after `request_minutes`.
- Our request:
  - `ask_bring_in` action → `asked`. Accepted only while `dogs` is out or possibly_out and
    `our_request` is none; otherwise ignored and logged.
  - The screen's On it → `acknowledged`. This works offline, since it is the neighbor's own
    answer.
  - Cleared to `none` when `dogs` becomes inside, or after `our_request_minutes`.
  - Back in while asked clears our request straight to `none` (no `acknowledged` step in
    between); nothing in HA depends on that middle step.
- The request alert (chime, wake) and the "Bring yours in?" card fire while `dogs` is out **or
  possibly out**. Today they need `their_out` (out only), and auto back in cleared the request.
  Now the request stays open through possibly out, because you said we can ask neighbors whose
  dogs are possibly out. The other alert conditions in `alert.yaml` are unchanged.

### Settings the device owns (config entities, editable on the screen and from HA)

| Number entity | Default live / test | Replaces |
|---|---|---|
| `back_in_minutes` | 15 / 10 | `input_number.p_neighbor_out_minutes` |
| `possibly_out_minutes` | 5 / 5 | `input_number.p_neighbor_possibly_out_minutes` |
| `request_minutes` | 20 / 2 | `input_number.p_neighbor_request_minutes` |
| `our_request_minutes` | 20 / 2 | `input_number.p_our_request_minutes` |

- These are ESPHome `number` entities with `entity_category: config`, `restore_value`, and
  defaults from per-env substitutions.
- The Settings › Dogs tab edits `back_in_minutes` locally. The `back_in_minutes` event and the
  5 s revert logic go away.

### Entities exposed to HA

| Entity | Type |
|---|---|
| `neighbor_name` | text sensor (display name, from the substitution) |
| `dogs` | text sensor (inside / possibly_out / out) |
| `back_in_at` | timestamp sensor (unknown when not counting down) |
| `request_to_us` | text sensor (none / sent / acknowledged) |
| `request_to_us_at` | timestamp sensor |
| `our_request` | text sensor (none / asked / acknowledged) |
| the four numbers above | number, config |

Everything else stays `internal: true` as today.

### API actions (HA → device)

- `acknowledge_request`: `request_to_us` sent → acknowledged; ignored otherwise.
- `ask_bring_in`: see the rules above.

These are ESPHome `api: actions:`. HA calls them as `esphome.wltdo_${env}_${neighbor}_<action>`.

### Events (device → HA)

Notifications need to know which neighbor triggered them. When `request_to_us` changes, the
device fires `esphome.dogs_${env}_request` with `neighbor`, `name` and `state`, plus
`source: screen`. It sends nothing else. `ev_dogs_out`, `ev_dogs_in`, `ev_ack` and
`ev_back_in_minutes` are removed, because HA reads the state.

### Unchanged

- `neighbor_status` (our dogs) is still read from `sensor.dogs_${env}_neighbor_status`.
- Connectivity, `api_up` / `ha_fresh`, and the offline card.
- The main page shows the local state at once: the "Sending…" wait for Letting out / Back in /
  On it goes away. Ask still waits for HA, so the existing `api_up` gate applies.
- The preview mock drives the same globals.

## HA side

### Remove (per env, after cut-over)

- **Helpers:**
  - `input_boolean.p_neighbor_out`
  - `timer.p_neighbor_out`
  - `timer.p_neighbor_request`
  - `input_select.p_neighbor_request`
  - `input_select.p_our_request`
  - the four `input_number`s above
- **Sensors:** `sensor.p_neighbor_dogs` and `sensor.p_neighbor_dogs_are`.
- **Automations:**
  - Dogs p Neighbor Events
  - the neighbor parts of Dogs p Lifecycle

### Add (generic, per env)

- **Screen discovery:** screens are found by entity id pattern, `sensor.wltdo_<env>_*_dogs`
  and so on. This avoids manual labels, so a new screen shows up as soon as it is adopted.
- **Aggregate template sensors:**
  - `sensor.p_neighbor_requests`: the count of screens with `request_to_us` sent or
    acknowledged. Attributes list the neighbor names, states and times.
  - `sensor.p_neighbors_out`: the count of screens with dogs out or possibly out, with a list
    in its attributes.
- **Scripts:**
  - `script.p_ack_requests` calls `acknowledge_request` on every screen whose request is
    `sent`.
  - `script.p_ask_neighbor(neighbor)` calls `ask_bring_in` on one screen.
- **Unreachable screens** *(builder's call)*: a screen whose entities are `unavailable` doesn't
  count in the aggregates. Its Dogs page row shows "Offline" with no Ask button. An On it that
  can't reach a screen is lost; that request expires on the screen. If the count drops to 0
  because a screen went offline, the notification is removed, and it comes back if the screen
  fires `sent` again. This flicker is accepted.
- **Our Back in** (override inside) needs no new code. Each screen clears its own request when
  `neighbor_status` reads inside. Today's special case ("Back in while ours already read
  inside clears the request directly") is dropped: a request can only be sent while ours reads
  possibly_out or out, so the screen sees the change to inside.
- **Notifications** (live and test; today they are test only):
  - The trigger is `esphome.p_request` with `state: sent`.
  - The message names the neighbor, for example "Smiths asked you to bring the dogs in".
  - On it / Back in buttons as today.
  - The notification updates on `acknowledged` and is removed when
    `sensor.p_neighbor_requests` reaches 0.
  - With several open requests, the notification lists every name.
- **Dogs page** (`/lovelace/dogs`, `/lovelace/dogs-test`):
  - **Card:**
    - With requests open: "Bring yours in?" plus "Smiths asked at 3:12 PM", or "2 neighbors
      asked".
    - Otherwise: a summary of the neighbors' dogs.
  - **Left tile:** On it, which runs `script.p_ack_requests`.
  - **Right tile:** our dogs, unchanged.
  - **Neighbor rows:** a row per screen showing its name and dogs state. Screens whose dogs are
    out or possibly out get an Ask button, then "Asked · waiting" / "Asked · they're on it".

## Second test screen (host build)

- A new device file runs the host/SDL board with the real HA data layer instead of
  `preview_mock.yaml`, for example `devices/wltdo-test-<neighbor2>-host.yaml`. It uses its own
  neighbor slug and name, and the WireGuard stand-in (`wireguard_off.yaml`).
- The host has no Wi-Fi component. The connectivity Wi-Fi layer needs a host stand-in that
  reports "up", in the same way `wireguard_off` stands in for the tunnel. *(Builder's call.)*
- `make preview` (mock, no HA) stays as it is.
- HA adopts it as an ESPHome device at the Mac's LAN address.

## Migration

1. Test first.
   - Build `wltdo-test-<neighbor>` and adopt it in HA. It is a new device name, so check
     whether HA needs a new ESPHome entry rather than a Reconfigure.
   - Build the generic HA pieces for test.
   - Run the guided steps.
   - Then remove the test helpers.
2. Live second, the same way. Accept a short window where the live screen is being re-adopted.
   Flash it when nothing is open. The new firmware starts at inside with no requests; the
   helpers' values are not carried over. *(Builder's call.)*
3. Update the docs:
   - README
   - architecture.md (§3, §6, §7, §14, §17)
   - state-diagrams.md §2–4
   - security-review.md and screen-owner-privacy-and-security.md: HA can now call two
     actions and read the neighbor's state and four settings.
   - the CLAUDE.md naming rule.

## Left to the builder

- Device files: one per env, neighbor and board, for example
  `devices/wltdo-test-smith-guition.yaml`. Per-device WireGuard keys follow the existing
  `wg_private_key_<env>` pattern, extended with the neighbor.
- Exact entity names, icons, and ESPHome component choices (template text sensor vs. sensor
  for timestamps).
- Behaviour after a reboot with no valid time: keep the saved state and hold expiries until the
  clock is valid.
- How the Dogs page builds rows from a dynamic list. Use `auto-entities` if it's installed,
  otherwise a template-driven card. Keep the look from the existing `button-card` templates.
- Test-step scripts: update test-step3/4/5/7 for the new entities and actions.
