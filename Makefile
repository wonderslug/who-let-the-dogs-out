# Local ESPHome CLI only (never the ESPHome Builder).
#   make setup
#   make build DEVICE=dog-screen-test-guition
#   make flash DEVICE=... [PORT=/dev/cu.usbserial-XXXX]   (USB)
#   make ota   DEVICE=... [ADDR=192.168.x.y]              (network; default: the tunnel IP)
#   make logs  DEVICE=... [PORT=... | ADDR=...]
#   WG=0       build/flash/ota/logs without the WireGuard tunnel (bench work on the LAN),
#              e.g. make flash DEVICE=dog-screen-test-guition WG=0, then ADDR=dog-screen-test.local
#   make preview          (desktop window, needs `brew install sdl2`)
#   make shots            (preview screenshots -> docs/screens/*.png)
#   make clean | make keys | make ha ARGS="get sensor.x"

DEVICE  ?= dog-screen-test-guition
VENV    := .venv
ESPHOME := $(VENV)/bin/esphome
CONFIG  := devices/$(DEVICE).yaml
# WG=0: has_wireguard "false" (no tunnel; common/wireguard_off.yaml).
WG      ?= 1
SUBS    := $(if $(filter 0,$(WG)),-s has_wireguard false)
# Network address for ota/logs. Default "OTA": ESPHome's own choice, i.e. wifi use_address =
# the tunnel IP when has_wireguard is "true" (10.8.10.3 test, 10.8.10.2 live), else
# dog-screen-<env>.local. ADDR=<ip or name> overrides it (HOST= still works as an alias).
ADDR    ?= $(HOST)
NETADDR := $(if $(ADDR),$(ADDR),OTA)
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
	$(ESPHOME) $(SUBS) compile $(CONFIG)

flash: setup
	@test -n "$(PORT)" || { echo "No USB serial port found; pass PORT=/dev/cu.*"; exit 1; }
	$(ESPHOME) $(SUBS) run --no-logs --device $(PORT) $(CONFIG)

ota: build
	$(ESPHOME) $(SUBS) upload --device $(NETADDR) $(CONFIG)

logs: setup
	$(ESPHOME) $(SUBS) logs --device $(if $(PORT),$(PORT),$(NETADDR)) $(CONFIG)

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
