// Household rules for the screen-owned neighbor state: our dogs' status and the two
// "please bring the dogs in" requests. Pure logic, no ESPHome includes, so it is unit
// tested on the host (`make test`) and included by YAML lambdas via `esphome: includes`.
// Design: docs/superpowers/specs/ (screen-owned neighbor state).
//
// All times are epoch seconds; 0 means unset. A tick with now <= 0 (clock not valid yet)
// changes nothing. Every function returns true only when the state changed.
#pragma once

namespace hh {

enum Dogs : int { INSIDE = 0, POSSIBLY_OUT = 1, OUT = 2 };

// All zero = dogs inside, no request open.
struct State {
  int dogs;            // Dogs
  int back_in_at;      // OUT: when the countdown ends
  int possibly_until;  // POSSIBLY_OUT: when it falls back to INSIDE
  int req_to_us;       // neighbor asked us: 0 none, 1 sent, 2 acknowledged
  int req_to_us_at;
  int our_req;         // we asked the neighbor: 0 none, 1 asked, 2 acknowledged
  int our_req_at;
};

struct Settings {
  int back_in_min;      // countdown after "let out"
  int possibly_min;     // time spent in POSSIBLY_OUT
  int request_min;      // neighbor's request expires after this
  int our_request_min;  // our request expires after this
};

inline bool let_out(State &s, int now, const Settings &cfg) {
  const State before = s;
  s.dogs = OUT;
  s.back_in_at = now > 0 ? now + cfg.back_in_min * 60 : 0;
  s.possibly_until = 0;
  return s.dogs != before.dogs || s.back_in_at != before.back_in_at ||
         s.possibly_until != before.possibly_until;
}

inline bool back_in(State &s) {
  const bool changed = s.dogs != INSIDE || s.back_in_at != 0 || s.possibly_until != 0 ||
                       s.our_req != 0 || s.our_req_at != 0;
  s.dogs = INSIDE;
  s.back_in_at = 0;
  s.possibly_until = 0;
  s.our_req = 0;
  s.our_req_at = 0;
  return changed;
}

// The neighbor asks us to bring our dogs in. status_code is the neighbor-visible code of
// our dogs' status (2 or 3 means out).
inline bool ask(State &s, int now, int status_code, bool online) {
  if (!online || (status_code != 2 && status_code != 3) || s.req_to_us != 0) return false;
  s.req_to_us = 1;
  s.req_to_us_at = now;
  return true;
}

inline bool on_it(State &s) {
  if (s.our_req != 1) return false;
  s.our_req = 2;
  return true;
}

inline bool ack_request(State &s) {
  if (s.req_to_us != 1) return false;
  s.req_to_us = 2;
  return true;
}

inline bool ask_bring_in(State &s, int now) {
  if (s.dogs == INSIDE || s.our_req != 0) return false;
  s.our_req = 1;
  s.our_req_at = now;
  return true;
}

inline bool tick(State &s, int now, const Settings &cfg, int status_code, bool status_fresh) {
  if (now <= 0) return false;
  bool changed = false;
  if (s.dogs == OUT && s.back_in_at == 0) {
    s.back_in_at = now + cfg.back_in_min * 60;
    changed = true;
  }
  if (s.dogs == OUT && now >= s.back_in_at) {
    s.dogs = POSSIBLY_OUT;
    s.possibly_until = now + cfg.possibly_min * 60;
    s.back_in_at = 0;
    changed = true;
  }
  if (s.dogs == POSSIBLY_OUT && now >= s.possibly_until) {
    s.dogs = INSIDE;
    s.possibly_until = 0;
    s.back_in_at = 0;
    s.our_req = 0;
    s.our_req_at = 0;
    changed = true;
  }
  if (s.req_to_us != 0 &&
      ((status_fresh && status_code == 1) || now >= s.req_to_us_at + cfg.request_min * 60)) {
    s.req_to_us = 0;
    changed = true;
  }
  if (s.our_req != 0 && now >= s.our_req_at + cfg.our_request_min * 60) {
    s.our_req = 0;
    changed = true;
  }
  return changed;
}

}  // namespace hh
