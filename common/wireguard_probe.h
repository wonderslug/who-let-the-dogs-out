// Firewall probe (test builds only: common/wireguard_probe.yaml). One TCP connect at a time
// from the tunnel address, non-blocking: start() opens it, poll() is called from the
// script's wait_until until it reports a result, so the UI never waits on a socket.
#pragma once

#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <string>
#include "lwip/sockets.h"

namespace dogs_probe {

enum Result { PENDING = 0, OPEN, BLOCKED, REFUSED, FAILED };

static int fd_ = -1;
static uint32_t started_ms_ = 0;
static int err_ = 0;

inline void close_() {
  if (fd_ >= 0) lwip_close(fd_);
  fd_ = -1;
}

// Connect from src_ip (the tunnel address, so the packets go through the tunnel) to dst:port.
inline Result start(const char *src_ip, const char *dst_ip, uint16_t port) {
  close_();
  err_ = 0;
  started_ms_ = esphome::millis();
  fd_ = lwip_socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (fd_ < 0) { err_ = errno; return FAILED; }
  lwip_fcntl(fd_, F_SETFL, lwip_fcntl(fd_, F_GETFL, 0) | O_NONBLOCK);
  sockaddr_in src{};
  src.sin_family = AF_INET;
  src.sin_port = 0;
  src.sin_addr.s_addr = inet_addr(src_ip);
  if (lwip_bind(fd_, (sockaddr *) &src, sizeof src) != 0) { err_ = errno; close_(); return FAILED; }
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  dst.sin_port = htons(port);
  dst.sin_addr.s_addr = inet_addr(dst_ip);
  if (lwip_connect(fd_, (sockaddr *) &dst, sizeof dst) == 0) { close_(); return OPEN; }
  if (errno == EINPROGRESS) return PENDING;
  err_ = errno;
  close_();
  return err_ == ECONNREFUSED ? REFUSED : (err_ == EHOSTUNREACH || err_ == ENETUNREACH) ? BLOCKED : FAILED;
}

// PENDING while the connect is in flight; BLOCKED once timeout_ms passed with no answer.
inline Result poll(uint32_t timeout_ms) {
  if (fd_ < 0) return FAILED;
  fd_set w;
  FD_ZERO(&w);
  FD_SET(fd_, &w);
  timeval tv{0, 0};
  if (lwip_select(fd_ + 1, nullptr, &w, nullptr, &tv) > 0) {
    int e = 0;
    socklen_t len = sizeof e;
    lwip_getsockopt(fd_, SOL_SOCKET, SO_ERROR, &e, &len);
    close_();
    err_ = e;
    if (e == 0) return OPEN;
    return e == ECONNREFUSED || e == ECONNRESET ? REFUSED : FAILED;
  }
  if (esphome::millis() - started_ms_ >= timeout_ms) {
    close_();
    return BLOCKED;
  }
  return PENDING;
}

inline const char *text(Result r) {
  switch (r) {
    case OPEN: return "OPEN";
    case BLOCKED: return "blocked";
    case REFUSED: return "blocked (refused)";
    case FAILED: return "error";
    default: return "...";
  }
}

inline int last_errno() { return err_; }

}  // namespace dogs_probe
