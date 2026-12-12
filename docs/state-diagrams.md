# How the dog states are decided

Each side decides its own household:

- **Our dogs** (the HA owner's): decided in Home Assistant from cameras and the patio door
  (§1).
- **Each neighbor's dogs and the requests** (the screen owner's): decided on that neighbor's
  screen, by the rules in `common/household.h` (§2–4). HA reads them from the screen's
  entities and can call two actions; the screen ignores an action that doesn't fit its state.

HA-owned entity ids use `p` = `dogs_live_` or `dogs_test_`. A screen's entities belong to its
device "WLTDO <env> <neighbor>" and are named `wltdo_<env>_<neighbor>_*`, with HA's area prefix
when the device has an area; `w` stands for that below. HA finds screens by device, not by id
(see [architecture.md §6](architecture.md#6-the-home-assistant-contract)). There can be any
number of neighbors.

## Timings

In HA (`input_number.p_…`), for our dogs:

| Setting | What it controls | Live | Test |
|---|---|---|---|
| `last_seen_minutes` | how long a backyard sighting counts as **out** | 5 | 2 |
| `possibly_out_max_minutes` | how long a door opening counts as **possibly out** (0 = no limit) | 0 | 0 |
| `override_minutes` | how long a manual inside/out lasts (for **out**, the auto back in countdown) | 30 | 2 |
| `auto_possibly_out_minutes` | how long our dogs stay **possibly out** after our auto back in | 5 | 5 |

On each screen (`number.w_…`, saved on the device; the defaults are substitutions in the device
file, and HA or the screen can change them):

| Setting | What it controls | Live | Test |
|---|---|---|---|
| `back_in_minutes` | the neighbor's "auto back in" countdown (Settings › Dogs on the screen) | 15 | 10 |
| `possibly_out_minutes` | how long the neighbor's dogs stay **possibly out** after auto back in | 5 | 5 |
| `request_minutes` | how long the neighbor's request to us stays open | 20 | 2 |
| `our_request_minutes` | how long our request to them stays open | 20 | 2 |

---

## 1. Our dogs — `sensor.p_status`

A template that checks these rules **in order**; the first match wins. It re-checks whenever an
input changes and every minute.

```mermaid
flowchart TD
    A{"Override set?<br/>input_select.p_override"} -- "inside / out" --> OV["= the override"]
    A -- none --> B{"All 6 dog cameras unavailable?<br/>(test: only when use_cameras is on)"}
    B -- yes --> U1["unknown"]
    B -- no --> Y{"A backyard camera sees<br/>a dog right now?"}
    Y -- yes --> OUT0["out<br/>(even if another dog is inside)"]
    Y -- no --> C{"Backyard sighting within<br/>last_seen_minutes?"}
    C -- yes --> OUT["out"]
    C -- no --> AB{"Auto back in newer than every<br/>sighting and door opening?"}
    AB -- "yes, within auto_possibly_out_minutes" --> P0["possibly_out"]
    AB -- "yes, later" --> IN0["inside"]
    AB -- no --> D{"Patio door opened after the last<br/>backyard AND last inside sighting?<br/>(and within possibly_out_max_minutes, if set)"}
    D -- yes --> P1["possibly_out"]
    D -- no --> E{"Inside sighting newer than<br/>backyard sighting?"}
    E -- yes --> IN["inside"]
    E -- no --> F{"Ever seen in the backyard?"}
    F -- yes --> P2["possibly_out<br/>(no time limit)"]
    F -- no --> U2["unknown"]
```

The sighting and door timestamps come from **Dogs p Tracking**; the auto back in timestamp
(`input_datetime.p_auto_back_in`) is described under the override below.

| Event | Records | Also |
|---|---|---|
| Backyard camera sees a dog (backpatio, backdoor, backyard) | `input_datetime.p_backyard_last_seen` | clears an **inside** override (an out override is confirmed, so its countdown keeps running) |
| Backyard camera stops seeing a dog (count back to 0) | `input_datetime.p_backyard_last_seen` | — (so "within last_seen_minutes" counts from when the dog left view) |
| Inside camera sees a dog (living room ×2, entrance) | `input_datetime.p_inside_last_seen` | clears any override and any auto back in waiting for the door |
| Patio door opens (test: also `input_boolean.dogs_test_patio_door` → on) | `input_datetime.p_patio_door_last_opened` | clears an **inside** override |
| Patio door closes while an auto back in is waiting (test: also the stand-in → off) | `input_datetime.p_auto_back_in` | turns `input_boolean.p_auto_back_in_pending` off |

Test only follows the real cameras and door while `input_boolean.dogs_test_use_cameras` is on.

The status does not track individual dogs. A dog a backyard camera can see makes it **out**, but
a dog in the yard that no camera can see is missed: if the other dog is then seen inside, the
status says **inside**. Cameras only record a new sighting when their count changes, so a
manual override is not cleared by a dog that sits still in view.

### The override — `input_select.p_override`

```mermaid
stateDiagram-v2
    [*] --> none
    none --> inside: Back in (page tile, phone button)
    none --> out: Letting out (page tile)
    inside --> out: Letting out
    out --> inside: Back in
    inside --> none: override_minutes pass
    out --> none: override_minutes pass (auto back in)
    inside --> none: any camera sighting
    out --> none: inside camera sighting
    inside --> none: patio door opens
```

`Dogs p Lifecycle` starts `timer.p_override` when the override is set and clears it when the
timer finishes. When the override ends, the status falls back to the camera rules above, so a
"Back in" can turn back into **possibly out** if the cameras last saw the dogs in the backyard.

### Auto back in after "Letting out"

As on a neighbor's screen: when an **out** override's countdown ends, our dogs are assumed back
in, but only once the patio door is closed.

```mermaid
stateDiagram-v2
    [*] --> out: Letting out
    out --> possibly_out: countdown ends, door closed
    out --> waiting: countdown ends, door open
    waiting --> possibly_out: door closes
    possibly_out --> inside: auto_possibly_out_minutes pass
    waiting --> [*]: inside camera sighting, or a new Letting out / Back in
```

- Countdown ends with the door closed: `Dogs p Lifecycle` stamps `input_datetime.p_auto_back_in`.
- Countdown ends with the door open: it turns `input_boolean.p_auto_back_in_pending` on, and
  **Dogs p Tracking** stamps the time when the door closes. Until then the open door gives
  **possibly out**.
- The stamp wins only while it is newer than every sighting and door opening, so a camera
  seeing a dog or the door opening again goes back to the normal rules.
- Door closed means `binary_sensor.patio_door` off; on test, the stand-in
  `input_boolean.dogs_test_patio_door` must also be off (the real door counts only while
  use_cameras is on).
- The page's right tile shows "Auto back in at 10:42 PM" during the countdown and "Auto back in
  when the door closes" while waiting.

### What the neighbor sees — `sensor.p_neighbor_status`

A copy of `sensor.p_status` limited to inside / possibly_out / out: when ours is `unknown` it
keeps its last good value (or `possibly_out` if it has none). Every screen's status card reads
this entity, and the screens use it to allow Ask and to clear requests to us.

---

## 2. Neighbor's dogs — `sensor.w_dogs` (on the screen)

Driven by the screen's "Letting out" / "Back in" tile, which changes the screen's saved state at
once, with or without the link. The countdown runs on the device (a 1 s tick), and the state
survives a reboot.

```mermaid
stateDiagram-v2
    [*] --> inside
    inside --> out: Letting out (back_in_at = now + back_in_minutes)
    possibly_out --> out: Letting out
    out --> inside: Back in
    possibly_out --> inside: Back in
    out --> possibly_out: countdown ends (auto back in)
    possibly_out --> inside: possibly_out_minutes pass
```

- `sensor.w_back_in_at` is the end of the countdown while **out**, unknown otherwise.
- During **possibly out** the screen's tile reads "YOUR DOGS · MAYBE OUT" with **Back in**.
- The tile ignores a second tap for 1 s, so a quick double tap doesn't undo itself.
- With no valid clock (after a reboot, before time sync) nothing expires; the countdown resumes
  once the clock is valid.

---

## 3. Neighbor's request to us — `sensor.w_request_to_us` (on the screen)

"Please bring your dogs in", sent from a screen.

```mermaid
stateDiagram-v2
    [*] --> none
    none --> sent: screen Ask (link up, HA states fresh, neighbor_status possibly_out or out)
    sent --> acknowledged: acknowledge_request action (our On it)
    sent --> none: neighbor_status reads inside
    acknowledged --> none: neighbor_status reads inside
    sent --> none: request_minutes pass
    acknowledged --> none: request_minutes pass
```

- Ask is blocked offline: the tile shows "Ask unavailable".
- Every change fires `esphome.p_request` with `neighbor`, `name`, `state` and `source: screen`.
- On it (page tile or phone button) runs `script.p_ack_requests`, which calls
  `esphome.wltdo_<env>_<neighbor>_acknowledge_request` on every reachable screen whose request
  is `sent`. One On it answers every open request.
- Back in on our side sets our override to inside. Each screen then sees
  `sensor.p_neighbor_status` read inside and clears its own request. A request can only be sent
  while ours reads possibly_out or out, so there is always a change to inside to see.
- **Phones (both env):** "Dogs p Screen Request Phones" notifies on `sent`, naming every
  neighbor with an open request ("Bench Test and Desk Test asked you to bring the dogs in"),
  with On it / Back in buttons that open the Dogs page. On `acknowledged` it switches to the
  quieter "On it" version once no request is still `sent`. It removes the notification when
  `sensor.p_neighbor_requests` reaches 0. Phones are listed only in `script.dogs_notify_phones`.
- A screen that is offline doesn't count. If that takes the count to 0 the notification is
  removed, and it comes back only if a screen fires `sent` again.

---

## 4. Our request to them — `sensor.w_our_request` (on the screen)

"Please bring your dogs in", sent from the HA Dogs page to one neighbor.

```mermaid
stateDiagram-v2
    [*] --> none
    none --> asked: ask_bring_in action (only while their dogs are out or possibly out)
    asked --> acknowledged: they tap On it on the screen (works offline)
    asked --> none: their dogs come in (Back in, or possibly out ends)
    acknowledged --> none: their dogs come in
    asked --> none: our_request_minutes pass
    acknowledged --> none: our_request_minutes pass
```

- The page's neighbor row shows Ask while that screen's dogs are out or possibly out and no
  request is open, then "Asked · waiting" and "Asked · they're on it". Ask runs
  `script.p_ask_neighbor` with the slug, which calls
  `esphome.wltdo_<env>_<neighbor>_ask_bring_in`.
- The screen ignores (and logs) `ask_bring_in` while its dogs are inside or a request is already
  open, so HA can't ask a neighbor whose dogs are in.
- The screen chimes and shows "Bring yours in?" while its dogs are out **or possibly out**; the
  request stays open through possibly out.

---

## HA aggregates

Built from the screens by a YAML package (copy in [ha/dogs_test_screens.yaml](ha/dogs_test_screens.yaml)):

| Entity | State | Attribute |
|---|---|---|
| `sensor.p_screens` | `ok` | `screens`: one entry per screen of this env (slug, name, available, dogs or `offline`, requests) |
| `sensor.p_neighbor_requests` | reachable screens with a request to us sent or acknowledged | `requests`: neighbor, name, state, at |
| `sensor.p_neighbors_out` | screens whose dogs are out or possibly out | `neighbors`: every screen with its dogs and our request |

A screen the list has shown stays in it (the template keeps last render's screens, with their
sensor ids, via `this`): while it is disconnected, even if HA deletes and re-creates its entities,
it shows as offline, and the list updates the moment its sensors come back, with whatever changed
on the screen while it was away. A newly adopted screen appears
on the once-a-minute re-render (`now()` in the template).

---

## Where each part shows up

| State | Screen (neighbor) | HA Dogs page (us) |
|---|---|---|
| `sensor.p_neighbor_status` | status card | — |
| `sensor.p_status` | — | right tile "YOUR DOGS · …" |
| `sensor.w_dogs` | right tile "YOUR DOGS · IN / MAYBE OUT / OUT" | card summary of every neighbor; the neighbor's row |
| `sensor.w_request_to_us` | left tile Asked · waiting / on it | card "Bring yours in?" ("<name> asked at …" or "N neighbors asked"), left tile On it |
| `sensor.w_our_request` | card "Bring yours in?", left tile On it | the neighbor's row: Asked · waiting / they're on it |

## Migration status

The rules above are the target. The test screens already run them, and the old test items
are **removed** from HA:

- Helpers: `input_boolean.dogs_test_neighbor_out`, `timer.dogs_test_neighbor_out`,
  `timer.dogs_test_neighbor_request`, `input_select.dogs_test_neighbor_request`,
  `input_select.dogs_test_our_request`, `input_number.dogs_test_neighbor_out_minutes`,
  `input_number.dogs_test_neighbor_possibly_out_minutes`,
  `input_number.dogs_test_neighbor_request_minutes`, `input_number.dogs_test_our_request_minutes`.
- Sensors: `sensor.dogs_test_neighbor_dogs` and `sensor.dogs_test_neighbor_dogs_are`.
- Automations: "Dogs Test Neighbor Events" and "Dogs Test Neighbor Request Phones" are deleted;
  "Dogs Test Lifecycle" keeps only our override and its countdown.

Still in HA for the test env, to remove at the cut-over:

- `script.dogs_test_notify_phones` (the phones list is `script.dogs_notify_phones` now).
- `timer.dogs_test_our_request` (unused).

`sensor.dogs_test_neighbor_status` stays: the screens read it.

Live is not migrated. The live screen still runs the old firmware, the `/lovelace/dogs` page
still uses the old button-card templates, the live package, scripts and automation are not
built yet, and the same old items as above are still in HA with `dogs_live_` (the
`input_boolean`, timers, `input_select`s and `input_number`s for the neighbor and our request,
`sensor.dogs_live_neighbor_dogs(_are)`, "Dogs Live Neighbor Events", the neighbor parts of
"Dogs Live Lifecycle"; live never had a request phones automation).
**Do not flash or OTA the live screen** until the checklist below.

## Live cut-over checklist

1. **Timing.** Pick a moment with nothing open: both households' dogs inside, no request either
   way. The old state is not carried over; the screen starts inside with no request.
2. **HA package.** Paste [ha/dogs_test_screens.yaml](ha/dogs_test_screens.yaml) as a new
   `dogs_live_screens.yaml` package with every `test` → `live` (names, unique_ids, entity ids
   `sensor.dogs_test_*` → `sensor.dogs_live_*`, and `{%- set env = 'test' -%}` → `'live'`).
   Keep the `{%- set _refresh = now().minute -%}` line, so the list re-renders every minute.
   Reload template entities.
3. **Scripts.** Copy each and change every hard-coded `dogs_test_` / `wltdo_test_`:
   - `script.dogs_test_ack_requests` → `script.dogs_live_ack_requests`: alias, description,
     `state_attr('sensor.dogs_test_screens', ...)` → `sensor.dogs_live_screens`, and the action
     `esphome.wltdo_test_{{ repeat.item }}_acknowledge_request` → `esphome.wltdo_live_...`.
   - `script.dogs_test_ask_neighbor` → `script.dogs_live_ask_neighbor`: alias, description, and
     the action `esphome.wltdo_test_{{ neighbor }}_ask_bring_in` → `esphome.wltdo_live_...`.
4. **Automation.** Copy "Dogs test Screen Request Phones" to "Dogs live Screen Request Phones"
   and change:
   - variables: `tag: dogs_test_neighbor_request` → `dogs_live_neighbor_request`,
     `act_on_it: DOGS_TEST_SCREEN_ON_IT` → `DOGS_LIVE_SCREEN_ON_IT`,
     `act_back_in: DOGS_TEST_SCREEN_BACK_IN` → `DOGS_LIVE_SCREEN_BACK_IN`,
     `page: /lovelace/dogs-test` → `/lovelace/dogs`;
   - triggers: `esphome.dogs_test_request` (both) → `esphome.dogs_live_request`,
     `sensor.dogs_test_neighbor_requests` → `sensor.dogs_live_neighbor_requests`, and the two
     `mobile_app_notification_action` actions to the new `DOGS_LIVE_SCREEN_*` ids;
   - actions: `sensor.dogs_test_neighbor_requests`, `sensor.dogs_test_status`,
     `script.dogs_test_ack_requests`, `input_select.dogs_test_override` → their `dogs_live_`
     ids; alias and description.
5. **Dogs page.** Replace the live view's (`/lovelace/dogs`) stack with a copy of the dogs-test
   one: every `variables.p: dogs_test_` → `dogs_live_`, and in the auto-entities
   `filter.template` both `sensor.dogs_test_neighbors_out` and `'p': 'dogs_test_'` → live
   (a Jinja filter can't read the card variables).
6. **Flash.** `make ota DEVICE=wltdo-live-1807pasadena-guition` (through the tunnel). Then in
   HA re-adopt the screen: the device is now "WLTDO live 1807pasadena" (new name), so add the new
   ESPHome entry and delete the old one. Check that `sensor.dogs_live_screens` lists it.
7. **Remove the old live items**, the same list as the test removal above with `dogs_live_`:
   the neighbor and our request helpers (`input_boolean`, two timers, two `input_select`s, four
   `input_number`s), `sensor.dogs_live_neighbor_dogs` and `_dogs_are`, "Dogs Live Neighbor
   Events", and the neighbor parts of "Dogs Live Lifecycle" (live has no old request phones
   automation). Then remove `script.dogs_test_notify_phones` and
   `timer.dogs_test_our_request` (and their live counterparts if present). Keep
   `sensor.dogs_live_neighbor_status`: the screen reads it.

