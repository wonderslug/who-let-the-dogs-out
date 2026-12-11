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

The screens list re-renders every minute (`now()` in the template), so a new screen, or one that
dropped out during a reload or reconnect, appears within a minute.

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

The rules above are the target, and the test screens already run them. Until the cut-over,
these old items are still in HA (per env unless noted):

- Helpers: `input_boolean.p_neighbor_out`, `timer.p_neighbor_out`, `timer.p_neighbor_request`,
  the neighbor request and our request `input_select`s, and the four `input_number`s for the
  neighbor's timings.
- Sensors: `sensor.p_neighbor_dogs` and `sensor.p_neighbor_dogs_are`.
- Automations: "Dogs p Neighbor Events", the neighbor parts of "Dogs p Lifecycle", and
  "Dogs Test Neighbor Request Phones" with `script.dogs_test_notify_phones`.
- Live: the screen still runs the old firmware, the `/lovelace/dogs` page still uses the old
  button-card templates, and the live package, scripts and automation are not built yet.

