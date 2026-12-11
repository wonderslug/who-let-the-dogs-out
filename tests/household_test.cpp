// Unit tests for common/household.h. Run with `make test`.
#include <cassert>
#include <cstdio>

#include "household.h"

static const hh::Settings S = {15, 5, 20, 20};
static const int T = 1'000'000;

static void let_out_sets_countdown() {
  hh::State s{};
  assert(hh::let_out(s, T, S));
  assert(s.dogs == hh::OUT);
  assert(s.back_in_at == T + 900);
}

static void let_out_without_time() {
  hh::State s{};
  assert(hh::let_out(s, 0, S));
  assert(s.dogs == hh::OUT && s.back_in_at == 0);
  assert(hh::tick(s, T, S, 1, true));
  assert(s.back_in_at == T + 900);
}

static void tick_waits_for_valid_time() {
  hh::State s{};
  s.dogs = hh::OUT;
  s.back_in_at = T - 1;
  assert(!hh::tick(s, 0, S, 1, true));
  assert(s.dogs == hh::OUT && s.back_in_at == T - 1);
}

static void auto_back_in_goes_possibly_out() {
  hh::State s{};
  hh::let_out(s, T, S);
  assert(!hh::tick(s, T + 899, S, 1, true));
  assert(hh::tick(s, T + 900, S, 1, true));
  assert(s.dogs == hh::POSSIBLY_OUT);
  assert(s.possibly_until == T + 900 + 300);
  assert(hh::tick(s, T + 1200, S, 1, true));
  assert(s.dogs == hh::INSIDE);
  assert(s.back_in_at == 0 && s.possibly_until == 0);
}

static void back_in_clears_our_request() {
  hh::State s{};
  hh::let_out(s, T, S);
  assert(hh::ask_bring_in(s, T));
  assert(s.our_req == 1);
  assert(hh::back_in(s));
  assert(s.dogs == hh::INSIDE && s.our_req == 0 && s.our_req_at == 0);
  assert(!hh::back_in(s));
}

static void possibly_out_to_inside_clears_our_request() {
  hh::State s{};
  hh::let_out(s, T, S);
  hh::tick(s, T + 900, S, 1, true);
  assert(hh::ask_bring_in(s, T + 900));
  assert(hh::tick(s, T + 1200, S, 1, true));
  assert(s.dogs == hh::INSIDE && s.our_req == 0);
}

static void ask_needs_online_and_our_dogs_out() {
  hh::State s{};
  assert(!hh::ask(s, T, 1, true));
  assert(!hh::ask(s, T, 3, false));
  assert(hh::ask(s, T, 2, true));
  assert(s.req_to_us == 1 && s.req_to_us_at == T);
  assert(!hh::ask(s, T, 2, true));
}

static void request_clears_when_ours_inside() {
  hh::State s{};
  hh::ask(s, T, 2, true);
  assert(hh::tick(s, T + 1, S, 1, true));
  assert(s.req_to_us == 0);
}

static void tick_ignores_stale_status() {
  hh::State s{};
  hh::ask(s, T, 2, true);
  assert(!hh::tick(s, T + 1, S, 1, false));
  assert(s.req_to_us == 1);
}

static void request_expires() {
  hh::State s{};
  hh::ask(s, T, 2, true);
  assert(!hh::tick(s, T + 1199, S, 2, true));
  assert(hh::tick(s, T + 1200, S, 2, true));
  assert(s.req_to_us == 0);
}

static void ack_request_only_from_sent() {
  hh::State s{};
  assert(!hh::ack_request(s));
  s.req_to_us = 1;
  assert(hh::ack_request(s));
  assert(s.req_to_us == 2);
  assert(!hh::ack_request(s));
}

static void ask_bring_in_rejected_when_inside() {
  hh::State s{};
  assert(!hh::ask_bring_in(s, T));
  assert(s.our_req == 0);
}

static void ask_bring_in_rejected_when_open() {
  hh::State s{};
  hh::let_out(s, T, S);
  assert(hh::ask_bring_in(s, T));
  assert(!hh::ask_bring_in(s, T + 1));
  assert(s.our_req_at == T);
}

static void ask_bring_in_accepted_when_possibly_out() {
  hh::State s{};
  s.dogs = hh::POSSIBLY_OUT;
  assert(hh::ask_bring_in(s, T));
  assert(s.our_req == 1 && s.our_req_at == T);
}

static void on_it_only_from_asked() {
  hh::State s{};
  assert(!hh::on_it(s));
  s.our_req = 1;
  assert(hh::on_it(s));
  assert(s.our_req == 2);
  assert(!hh::on_it(s));
}

static void our_request_expires() {
  hh::State s{};
  s.dogs = hh::OUT;
  s.back_in_at = T + 100000;
  hh::ask_bring_in(s, T);
  assert(!hh::tick(s, T + 1199, S, 1, true));
  assert(hh::tick(s, T + 1200, S, 1, true));
  assert(s.our_req == 0);
}

int main() {
  let_out_sets_countdown();
  let_out_without_time();
  tick_waits_for_valid_time();
  auto_back_in_goes_possibly_out();
  back_in_clears_our_request();
  possibly_out_to_inside_clears_our_request();
  ask_needs_online_and_our_dogs_out();
  request_clears_when_ours_inside();
  tick_ignores_stale_status();
  request_expires();
  ack_request_only_from_sent();
  ask_bring_in_rejected_when_inside();
  ask_bring_in_rejected_when_open();
  ask_bring_in_accepted_when_possibly_out();
  on_it_only_from_asked();
  our_request_expires();
  std::puts("ok");
  return 0;
}
