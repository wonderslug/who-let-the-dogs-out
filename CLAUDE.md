# CLAUDE.md

ESPHome project; see README.md. Conventions:

- CLI only: `make build|flash|ota|logs DEVICE=...`. Never use the ESPHome Builder.
- ESPHome is pinned in requirements.txt and installed in `.venv`. Bump the pin deliberately.
- Boards (`boards/`) contain hardware only and must expose ids `main_display`, `main_touch`,
  `backlight`, script `chime_play`. UI (`common/ui/`) uses only those ids; board-only features are
  substitutions such as `has_speaker`. Boards without a speaker include `common/chime_visual.yaml`
  as their `chime_play`; boards with one play the sound and run `chime_flash`
  (`common/chime_flash.yaml`) for the same pulse.
- Only `common/display_power.yaml` controls the backlight; other files call `wake_screen(reason)`
  (or `backlight_preview` for sliders). `night_active` comes from `common/night_mode.yaml`.
- `api_up` / `offline_reason` come from `common/connectivity_core.yaml`. Test-only code (failure
  simulation) goes in files that only `wltdo-test-*` devices include, never in live builds.
- HA-owned entities are `dogs_${env}_*`; events are `esphome.dogs_${env}_*` via
  `homeassistant.event` (no "allow device to perform HA actions"). Screen-owned entities belong to
  the device "WLTDO ${env} ${neighbor}" (`common/household.yaml`); their ids are
  `wltdo_${env}_${neighbor}_*` but may carry an HA area prefix, so HA finds screens by device
  model `wltdo` and device name, never by entity id. API actions are
  `esphome.wltdo_${env}_${neighbor}_*`. Attach UI behaviour to HA sensors with `!extend`.
- Never commit `secrets.yaml` or `.env`. Do not create anything in Home Assistant.
- One page per file in `common/ui/`.
