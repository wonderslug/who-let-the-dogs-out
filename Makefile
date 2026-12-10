# Local ESPHome CLI only (never the ESPHome Builder).
#   make setup
#   make build DEVICE=dog-screen-test-guition
#   make flash DEVICE=... [PORT=/dev/cu.usbserial-XXXX]   (USB)
#   make ota   DEVICE=... [HOST=dog-screen-test.local]    (network)
#   make logs  DEVICE=... [PORT=... | HOST=...]
#   make preview          (desktop window, needs `brew install sdl2`)
#   make shots            (preview screenshots -> docs/screens/*.png)
#   make clean | make keys | make ha ARGS="get sensor.x"

DEVICE  ?= dog-screen-test-guition
VENV    := .venv
ESPHOME := $(VENV)/bin/esphome
CONFIG  := devices/$(DEVICE).yaml
# Host defaults to the ESPHome name: dog-screen-<env>.local
HOST    ?= $(shell echo $(DEVICE) | sed -E 's/^(dog-screen-[a-z]+)-.*/\1/').local
PORT    ?= $(firstword $(wildcard /dev/cu.usbserial* /dev/cu.wchusbserial* /dev/cu.usbmodem*))

.PHONY: setup build flash ota logs clean keys ha preview shots

$(ESPHOME): requirements.txt
	python3 -m venv $(VENV)
	$(VENV)/bin/pip install -q -r requirements.txt
	@touch $(ESPHOME)

setup: $(ESPHOME) devices/secrets.yaml

# ESPHome resolves !secret relative to the device file; keep the real file at the root.
devices/secrets.yaml:
	ln -s ../secrets.yaml devices/secrets.yaml

build: setup
	$(ESPHOME) compile $(CONFIG)

flash: setup
	@test -n "$(PORT)" || { echo "No USB serial port found; pass PORT=/dev/cu.*"; exit 1; }
	$(ESPHOME) run --no-logs --device $(PORT) $(CONFIG)

ota: setup
	$(ESPHOME) upload --device $(HOST) $(CONFIG)

logs: setup
	$(ESPHOME) logs --device $(if $(PORT),$(PORT),$(HOST)) $(CONFIG)

clean:
	$(RM) -r devices/.esphome .esphome

keys:
	@echo "api_encryption_key: \"$$(openssl rand -base64 32)\""
	@echo "ota_password: \"$$(openssl rand -hex 12)\""

ha:
	@scripts/ha $(ARGS)

# Desktop preview: runs the UI in an SDL window (no device, no Home Assistant).
PREVIEW := devices/preview-host.yaml
PREVIEW_BIN := devices/.esphome/build/dog-screen-preview/.pioenvs/dog-screen-preview/program

preview: setup
	$(ESPHOME) compile $(PREVIEW)
	$(PREVIEW_BIN)

# Take the screenshots headlessly-ish (window opens briefly) and convert BMP -> PNG.
shots: setup
	$(ESPHOME) compile $(PREVIEW)
	rm -rf .shots && mkdir -p .shots docs/screens
	PREVIEW_SHOTS=1 ESPHOME_SNAPSHOT_DIR=$(CURDIR)/.shots $(PREVIEW_BIN)
	$(VENV)/bin/python scripts/bmp2png.py .shots docs/screens
	rm -rf .shots
