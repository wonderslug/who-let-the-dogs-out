// Wi-Fi setup helpers for devices (common/wifi_setup.yaml). Written against ESPHome 2026.11.0
// (esphome/components/wifi/wifi_component.{h,cpp}, automation.h); re-check them when bumping the pin.
#pragma once

#include <atomic>
#include <cstring>
#include <string>

#include <esp_event.h>
#include <esp_wifi.h>

#include "esphome/components/wifi/wifi_component.h"
#include "esphome/core/application.h"
#include "esphome/core/log.h"
#include "esphome/core/preferences.h"

namespace dogs_wifi {

using esphome::wifi::global_wifi_component;
using esphome::wifi::SavedWifiSettings;
static const char *const TAG = "wifi_setup";

// ---- "Is a network saved?" -----------------------------------------------------------
// WiFiComponent::has_sta() is true when the component has any network configured: from the
// YAML (none on live builds), loaded from flash in start(), or set by save_wifi_sta() (captive
// portal, wifi.configure). get_sta() returns the selected one. An empty SSID does not count:
// wifi.configure "reverts" to an empty network when there was none before (see after_attempt).
inline bool network_saved() {
  auto *w = global_wifi_component;
  return w != nullptr && w->has_sta() && !w->get_sta().get_ssid().empty();
}

inline std::string saved_ssid() { return network_saved() ? std::string(global_wifi_component->get_sta().get_ssid().c_str()) : ""; }
inline std::string saved_password() { return network_saved() ? std::string(global_wifi_component->get_sta().get_password().c_str()) : ""; }

// ---- Where the saved network lives in flash ---------------------------------------------
// WiFiComponent::start() keys the SavedWifiSettings record on 88491487 when has_sta() is false
// at that moment (always true at boot without YAML networks), else on the config hash.
// start() runs again on every disable()/enable() (wifi.configure does that) and then, with a
// network set, switches to the config-hash key: later save_wifi_sta() calls (the revert of a
// failed attempt, a second attempt, the captive portal) land on that key, which boot never
// reads, and the next start() loads whatever stale record is there. So after every attempt we
// put the right record on the boot key ourselves and erase the other one.
static constexpr uint32_t KEY_NO_YAML = 88491487UL;  // wifi_component.cpp start()

inline uint32_t boot_key(bool yaml_networks) { return yaml_networks ? esphome::App.get_config_version_hash() : KEY_NO_YAML; }

inline void write_record(uint32_t key, const std::string &ssid, const std::string &password) {
  SavedWifiSettings s{};
  strncpy(s.ssid, ssid.c_str(), sizeof(s.ssid) - 1);
  strncpy(s.password, password.c_str(), sizeof(s.password) - 1);
  auto pref = esphome::global_preferences->make_preference<SavedWifiSettings>(key, true);
  pref.save(&s);
}

// Preferences only load a record of the expected size, so a 1-byte blob reads as "nothing saved".
inline void erase_record(uint32_t key) {
  uint8_t zero = 0;
  auto pref = esphome::global_preferences->make_preference<uint8_t>(key, true);
  pref.save(&zero);
}

inline bool read_record(uint32_t key, SavedWifiSettings &out) {
  auto pref = esphome::global_preferences->make_preference<SavedWifiSettings>(key, true);
  return pref.load(&out);
}

// Drop every network and restart the component: start() finds nothing (the records are
// erased first), so it brings up the AP and the captive portal (setup mode).
inline void drop_to_setup_mode() {
  auto *w = global_wifi_component;
  w->disable();
  w->clear_sta();
  w->enable();
}

// After a wifi.configure attempt (save: true). WiFiConfigureAction (automation.h):
//  - start: saves the new network (save_wifi_sta), disable() + enable() to connect to it
//  - success: on_connect when connected to the new SSID
//  - timeout: save_wifi_sta(old_sta_) + reconnect, i.e. it DOES go back to the previously saved
//    network; on_error once connected to it (SSID differs), or after a second timeout. With no
//    previous network old_sta_ is empty, so it "saves" an empty SSID and waits a second timeout.
inline void after_attempt(bool ok, bool yaml_networks, const std::string &prev_ssid, const std::string &prev_pw) {
  const uint32_t key = boot_key(yaml_networks);
  if (!yaml_networks)
    erase_record(esphome::App.get_config_version_hash());
  if (ok) {
    write_record(key, saved_ssid(), saved_password());
    ESP_LOGI(TAG, "saved '%s'", saved_ssid().c_str());
  } else if (!prev_ssid.empty()) {
    write_record(key, prev_ssid, prev_pw);  // the action already switched back to it in memory
    ESP_LOGI(TAG, "kept the previous network '%s'", prev_ssid.c_str());
  } else {
    erase_record(key);
    ESP_LOGI(TAG, "nothing saved before: back to setup mode (hotspot)");
  }
  esphome::global_preferences->sync();
  if (!ok && prev_ssid.empty())
    drop_to_setup_mode();
}

// Every few seconds while connected: the boot record must match the network in use (covers
// a captive-portal save after an on-screen attempt in the same boot), and the config-hash key
// must stay empty. Writes only when something differs.
inline void persist_check(bool yaml_networks) {
  if (!network_saved() || !global_wifi_component->is_connected())
    return;
  const uint32_t key = boot_key(yaml_networks);
  SavedWifiSettings cur{};
  const std::string ssid = saved_ssid(), pw = saved_password();
  bool changed = false;
  if (!read_record(key, cur) || ssid != cur.ssid || pw != cur.password) {
    write_record(key, ssid, pw);
    changed = true;
  }
  if (!yaml_networks && read_record(esphome::App.get_config_version_hash(), cur)) {
    erase_record(esphome::App.get_config_version_hash());
    changed = true;
  }
  if (changed) {
    ESP_LOGI(TAG, "saved network record updated ('%s')", ssid.c_str());
    esphome::global_preferences->sync();
  }
}

// Settings > Forget: erase both records, drop the network, setup mode.
inline void forget(bool yaml_networks) {
  erase_record(boot_key(yaml_networks));
  if (!yaml_networks)
    erase_record(esphome::App.get_config_version_hash());
  esphome::global_preferences->sync();
  drop_to_setup_mode();
}

// ---- Scanning ------------------------------------------------------------------------------
// WiFiComponent::start_scanning() moves the connection state machine to STA_SCANNING, which
// then reconnects; instead start the driver scan directly. The component's own SCAN_DONE
// handler stores the records in get_scan_result() (all of them while keep_scan_results is
// set), and our handler only counts finished scans so the YAML knows when to read them.
inline std::atomic<uint32_t> &scan_done_count() {
  static std::atomic<uint32_t> n{0};
  return n;
}

inline void on_scan_done(void *, esp_event_base_t, int32_t, void *) { scan_done_count()++; }

// Returns false if the scan could not start (another scan running: its results still arrive).
inline bool scan_start() {
  static bool registered = false;
  if (!registered) {
    registered = esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_SCAN_DONE, &on_scan_done, nullptr,
                                                     nullptr) == ESP_OK;
  }
  auto *w = global_wifi_component;
  w->set_keep_scan_results(true);
  if (!w->has_sta()) {
    // Setup mode: the state machine is idle (loop() ignores it without networks), so the
    // component's own scan is safe and also turns the station interface on next to the AP.
    w->start_scanning();
    return true;
  }
  wifi_scan_config_t cfg{};
  cfg.show_hidden = true;
  cfg.scan_type = WIFI_SCAN_TYPE_ACTIVE;
  cfg.scan_time.active.min = 100;
  cfg.scan_time.active.max = 300;
  const esp_err_t err = esp_wifi_scan_start(&cfg, false);
  if (err != ESP_OK)
    ESP_LOGW(TAG, "scan start: %s", esp_err_to_name(err));
  return err == ESP_OK;
}

inline void scan_release() { global_wifi_component->set_keep_scan_results(false); }

}  // namespace dogs_wifi
