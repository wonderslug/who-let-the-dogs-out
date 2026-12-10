# CLAUDE.md

ESPHome project; see README.md. Conventions:

- CLI only: `make build|flash|ota|logs DEVICE=...`. Never use the ESPHome Builder.
- ESPHome is pinned in requirements.txt and installed in `.venv`. Bump the pin deliberately.
- Boards (`boards/`) contain hardware only and must expose ids `main_display`, `main_touch`,
  `backlight`, script `chime_play`. UI (`common/ui/`) uses only those ids; board-only features are
  substitutions such as `has_speaker`. Boards without a speaker include `common/chime_visual.yaml`
  as their `chime_play`.
- Only `common/display_power.yaml` controls the backlight; other files call `wake_screen(reason)`
  (or `backlight_preview` for sliders). `night_active` comes from `common/night_mode.yaml`.
- `api_up` / `offline_reason` come from `common/connectivity_core.yaml`. Test-only code (failure
  simulation) goes in files that only `dog-screen-test-*` devices include, never in live builds.
- Every HA entity is `dogs_${env}_*`; events are `esphome.dogs_${env}_*` via `homeassistant.event`
  (no "allow device to perform HA actions"). Attach UI behaviour to HA sensors with `!extend`.
- Never commit `secrets.yaml` or `.env`. Do not create anything in Home Assistant.
- One page per file in `common/ui/`.
