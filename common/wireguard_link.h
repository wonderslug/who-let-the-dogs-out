// Secure-link liveness for common/wireguard.yaml (devices with has_wireguard: "true").
//
// ESPHome's wireguard.peer_online is "a session key is still valid". Keys live up to 180 s
// (REJECT_AFTER_TIME) and a healthy tunnel only re-handshakes every 120 s, so neither
// peer_online nor the handshake age notices a dead router for up to 3 minutes. This file
// reads the peer's own timestamps (esphome/wireguard 0.4.8, the library ESPHome 2026.11.0
// pins) to tell how long the router has been silent, and asks for a fresh handshake when
// nothing has come back for a while: the router's handshake response proves it is alive
// without sending anything through its firewall.
//
// All times are lwIP sys_now() milliseconds (the library's clock). Touches library state
// only under the lwIP core lock.
#pragma once

#include "esphome/core/helpers.h"   // LwIPLock
#include "esp_sntp.h"

extern "C" {
#include "lwip/netif.h"
#include "lwip/dns.h"
#include "wireguard.h"             // the library's src/ (struct wireguard_device / wireguard_peer)
#include "wireguard-platform.h"     // wireguard_sys_now()
}

namespace dogs_wg {

struct Link {
  bool netif = false;          // the tunnel interface exists (connection started)
  uint32_t heard_ago_ms = 0;   // since the last authenticated packet or handshake from the router
  bool heard = false;          // anything heard at all since the connection started
  uint32_t handshake_ago_ms = 0;
  bool handshake = false;
  char endpoint[24] = "-";     // router's current outer address ip:port
};

// The wg netif created by esp_wireguard_connect (name "wg"); nullptr when stopped.
inline wireguard_device *device_() {
  for (struct netif *n = netif_list; n != nullptr; n = n->next)
    if (n->name[0] == 'w' && n->name[1] == 'g' && n->state != nullptr)
      return static_cast<wireguard_device *>(n->state);
  return nullptr;
}

inline wireguard_peer *peer_(wireguard_device *d) {
  if (d == nullptr) return nullptr;
  for (auto &p : d->peers)
    if (p.valid) return &p;
  return nullptr;
}

// Snapshot of the router's peer. If it has been silent for poke_after_ms, request a new
// handshake (the library sends it on its next 400 ms tick, at most one per 5 s).
inline Link read(uint32_t poke_after_ms) {
  Link l;
  esphome::LwIPLock lock;
  wireguard_peer *p = peer_(device_());
  if (p == nullptr) return l;
  l.netif = true;
  const uint32_t now = wireguard_sys_now();
  const uint32_t rx = p->last_rx, hs = p->latest_handshake_millis;
  const uint32_t last = (rx != 0 && (hs == 0 || (int32_t) (rx - hs) > 0)) ? rx : hs;
  if (last != 0) {
    l.heard = true;
    l.heard_ago_ms = now - last;
  }
  if (hs != 0) {
    l.handshake = true;
    l.handshake_ago_ms = now - hs;
  }
  if (!l.heard || l.heard_ago_ms >= poke_after_ms) p->send_handshake = true;
  const ip4_addr_t *ip = ip_2_ip4(&p->ip);
  snprintf(l.endpoint, sizeof l.endpoint, "%u.%u.%u.%u:%u", ip4_addr1_16(ip), ip4_addr2_16(ip),
           ip4_addr3_16(ip), ip4_addr4_16(ip), (unsigned) p->port);
  return l;
}

// Forget cached DNS answers, so the next connection attempt resolves the endpoint name again.
// lwIP keeps an answer for its whole TTL: after moving from the home LAN (split DNS: the
// router's LAN address) to another network, or after the public IP changed, the tunnel would
// keep knocking on the old address until the TTL ran out (pfSense host overrides: 1 h).
inline void forget_endpoint() {
  esphome::LwIPLock lock;
  dns_clear_cache();
}

// sntp starts at boot, before Wi-Fi: its first request fails and lwIP backs off (15 s, then
// 30 s), so the clock - which the tunnel waits for - could take ~30 s after Wi-Fi connects.
// Restart it on connect so it asks at once (ESP-IDF adds a random 0-5 s startup delay).
inline void kick_sntp() {
  if (esp_sntp_enabled()) esp_sntp_restart();
}

}  // namespace dogs_wg
