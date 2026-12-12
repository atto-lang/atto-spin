// Host-only reference for callback tickets and owner exclusion.
// Certificate booleans are model inputs, not compiler-generated evidence.
#include <array>
#include <atomic>
#include <barrier>
#include <cassert>
#include <cstdint>
#include <iostream>
#include <limits>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <thread>
#ifdef NDEBUG
#error Assertions must be enabled
#endif

using Count = std::uint64_t;
constexpr Count max_count = 9223372036854775807ULL;
struct Certificate {
  bool capture_free, nonparking, no_loan_result;
  bool valid() const { return capture_free && nonparking && no_loan_result; }
};
struct Token {
  std::size_t slot, owner;
  Count generation, ticket;
  bool operator==(const Token&) const = default;
};
struct Slot {
  bool present = false;
  Count generation = 0, ticket = 0;
  std::optional<Token> active;
  bool cancellation_requested = false;
  bool operator==(const Slot&) const = default;
};
template<std::size_t S=2, std::size_t O=2> struct State {
  static_assert(S>0 && O>0);
  std::array<Slot,S> slots{};
  std::array<std::optional<Token>,O> owners{};
  bool operator==(const State&) const = default;
};
template<std::size_t S=2, std::size_t O=2> class Registry {
  mutable std::mutex mu_;
  State<S,O> state_;
  Count ceiling_;
  void invariant() const {
    for (std::size_t i=0;i<state_.slots.size();++i) {
      const auto& s=state_.slots[i];
      assert(s.generation<=ceiling_ && s.ticket<=ceiling_);
      assert(!s.cancellation_requested || s.active);
      if (s.active) {
        const auto& t=*s.active;
        assert(s.present && t.slot==i && t.generation==s.generation);
        assert(t.ticket==s.ticket && t.ticket>0 && t.owner<state_.owners.size());
        assert(state_.owners[t.owner]==s.active);
      }
    }
    for (std::size_t i=0;i<state_.owners.size();++i) {
      if (state_.owners[i]) {
        const auto& t=*state_.owners[i];
        assert(t.owner==i && t.slot<state_.slots.size());
        assert(state_.slots[t.slot].active==state_.owners[i]);
      }
    }
  }
public:
  explicit Registry(Count ceiling=max_count):ceiling_(ceiling) { assert(ceiling>0 && ceiling<=max_count); }
  State<S,O> snapshot() const { std::lock_guard lock(mu_); invariant(); return state_; }
  bool install(std::size_t slot, Certificate cert) {
    std::lock_guard lock(mu_);
    if (slot>=state_.slots.size() || !cert.valid()) return false;
    auto& s=state_.slots[slot];
    if (s.active || s.generation==ceiling_) return false;
    ++s.generation; s.present=true; invariant(); return true;
  }
  bool remove(std::size_t slot) {
    std::lock_guard lock(mu_);
    if (slot>=state_.slots.size()) return false;
    auto& s=state_.slots[slot];
    if (!s.present || s.active || s.generation==ceiling_) return false;
    ++s.generation; s.present=false; invariant(); return true;
  }
  std::optional<Token> acquire(std::size_t slot, std::size_t owner,
                                Count generation, bool explicit_mut) {
    std::lock_guard lock(mu_);
    if (slot>=state_.slots.size() || owner>=state_.owners.size() || !explicit_mut) return {};
    auto& s=state_.slots[slot];
    if (!s.present || s.active || s.generation!=generation || s.ticket==ceiling_
        || state_.owners[owner]) return {};
    Token t{slot,owner,generation,++s.ticket};
    s.active=t; s.cancellation_requested=false; state_.owners[owner]=t; invariant(); return t;
  }
  // Cancellation is a request only. The callback must reach its actual
  // completion/cleanup boundary before release; never free authority early.
  bool request_cancel(Token token) {
    std::lock_guard lock(mu_);
    if (token.slot>=state_.slots.size() || token.owner>=state_.owners.size()) return false;
    auto& s=state_.slots[token.slot];
    if (s.active!=token || state_.owners[token.owner]!=token) return false;
    s.cancellation_requested=true; invariant(); return true;
  }
  bool release(Token token) {
    std::lock_guard lock(mu_);
    if (token.slot>=state_.slots.size() || token.owner>=state_.owners.size()) return false;
    auto& s=state_.slots[token.slot];
    if (s.active!=token || state_.owners[token.owner]!=token) return false;
    s.active.reset(); s.cancellation_requested=false;
    state_.owners[token.owner].reset(); invariant(); return true;
  }
};
constexpr Certificate valid{true,true,true};
struct ScopedRelease {
  Registry<>& registry;
  Token token;
  ScopedRelease(Registry<>& r, Token t):registry(r),token(t) {}
  ScopedRelease(const ScopedRelease&)=delete;
  ScopedRelease& operator=(const ScopedRelease&)=delete;
  ~ScopedRelease() { const bool released=registry.release(token); assert(released); }
};
int main() {
  std::size_t denied=0, issued=0, exceptions=0, cancellation=0, stale_cancel=0;
  for (Count ceiling=1;ceiling<=12;++ceiling) {
    Registry r(ceiling);
    for (int mask=0;mask<7;++mask) {
      const auto before=r.snapshot();
      assert(!r.install(0,{bool(mask&1),bool(mask&2),bool(mask&4)}));
      assert(r.snapshot()==before); ++denied;
    }
    assert(r.install(0,valid) && r.install(1,valid));
    std::optional<Token> previous;
    for (Count i=1;i<=ceiling;++i) {
      const auto before=r.snapshot();
      assert(!r.acquire(0,0,0,true) && !r.acquire(0,0,1,false));
      assert(r.snapshot()==before); denied+=2;
      auto current=r.acquire(0,0,1,true); assert(current && current->ticket==i); ++issued;
      const auto held=r.snapshot();
      assert(!r.acquire(1,0,1,true)); assert(!r.acquire(0,1,1,true));
      assert(!r.install(0,valid) && !r.remove(0)); denied+=4;
      if (previous) { assert(!r.release(*previous)); ++denied; }
      auto wrong=*current; wrong.owner=1; assert(!r.release(wrong)); ++denied;
      wrong=*current; ++wrong.generation; assert(!r.release(wrong)); ++denied;
      assert(r.snapshot()==held);
      if (previous) {
        assert(!r.request_cancel(*previous)); assert(r.snapshot()==held); ++stale_cancel;
      }
      assert(r.request_cancel(*current));
      const auto cancelling=r.snapshot();
      assert(cancelling.slots[0].cancellation_requested && cancelling.owners[0]==current);
      assert(r.request_cancel(*current)); assert(r.snapshot()==cancelling);
      assert(!r.acquire(1,0,1,true) && !r.remove(0) && !r.install(0,valid));
      assert(r.snapshot()==cancelling); ++cancellation;
      // A different owner can proceed on the other slot.
      auto independent=r.acquire(1,1,1,true); assert(independent); ++issued;
      assert(r.release(*independent));
      try { ScopedRelease guard{r,*current}; throw std::runtime_error("injected failure"); }
      catch (const std::runtime_error&) { ++exceptions; }
      const auto released=r.snapshot();
      assert(!released.slots[0].active && !released.owners[0] && !released.slots[0].cancellation_requested);
      assert(!r.release(*current)); assert(r.snapshot()==released); ++denied;
      previous=current;
    }
    auto before=r.snapshot(); assert(!r.acquire(0,0,1,true)); assert(r.snapshot()==before); ++denied;
    for(Count g=1;g<ceiling;++g) assert(r.install(0,valid));
    before=r.snapshot(); assert(!r.install(0,valid) && !r.remove(0)); assert(r.snapshot()==before); denied+=2;
  }
  // Two callers contend for the same owner via different slots. The winning
  // token remains live through the second barrier, so exactly one can enter.
  constexpr int rounds=1000;
  Registry shared;
  assert(shared.install(0,valid) && shared.install(1,valid));
  std::barrier gate(2);
  std::array<std::atomic<int>,rounds> wins{};
  auto contender=[&](std::size_t slot) {
    for(int i=0;i<rounds;++i) {
      gate.arrive_and_wait();
      auto t=shared.acquire(slot,0,1,true);
      if(t) ++wins[i];
      gate.arrive_and_wait();
      if(t) assert(shared.release(*t));
      gate.arrive_and_wait();
    }
  };
  std::thread a(contender,0), b(contender,1);
  a.join(); b.join();
  for(const auto& w:wins) assert(w.load()==1);
  assert(!shared.snapshot().owners[0]);
  // Race cancellation against a competing acquisition, with the first
  // invocation deliberately held until both operations have completed.
  Registry cancelling;
  assert(cancelling.install(0,valid) && cancelling.install(1,valid));
  for(int i=0;i<rounds;++i) {
    auto first=cancelling.acquire(0,0,1,true); assert(first);
    std::thread cancel([&]{assert(cancelling.request_cancel(*first));});
    std::thread compete([&]{assert(!cancelling.acquire(1,0,1,true));});
    cancel.join(); compete.join();
    auto state=cancelling.snapshot();
    assert(state.slots[0].cancellation_requested && state.owners[0]==first);
    assert(cancelling.release(*first));
    auto second=cancelling.acquire(1,0,1,true); assert(second);
    assert(!cancelling.request_cancel(*first));
    assert(cancelling.snapshot().owners[0]==second);
    assert(cancelling.release(*second));
  }
  // Eight slots contend for four owners, exactly two contenders per owner.
  // Hold every successful acquisition through the second barrier.
  constexpr std::size_t slots=8, owners=4;
  Registry<slots,owners> many;
  for(std::size_t s=0;s<slots;++s) assert(many.install(s,valid));
  std::barrier many_gate(static_cast<std::ptrdiff_t>(slots));
  std::array<std::array<std::atomic<int>,owners>,rounds> counts{};
  std::array<std::thread,slots> threads;
  for(std::size_t s=0;s<slots;++s) threads[s]=std::thread([&,s]{
    for(int i=0;i<rounds;++i) {
      const auto o=(s+static_cast<std::size_t>(i))%owners;
      many_gate.arrive_and_wait();
      auto lease=many.acquire(s,o,1,true);
      if(lease) { ++counts[i][o]; assert(many.request_cancel(*lease)); }
      many_gate.arrive_and_wait();
      if(lease) assert(many.release(*lease));
      many_gate.arrive_and_wait();
    }
  });
  for(auto& t:threads) t.join();
  for(const auto& row:counts) for(const auto& count:row) assert(count.load()==1);
  const auto final=many.snapshot();
  for(const auto& o:final.owners) assert(!o);
  for(const auto& s:final.slots) assert(!s.active && !s.cancellation_requested);
  std::cout<<"CALLBACK_MULTI_OWNER_PASS slots="<<slots<<" owners="<<owners
           <<" rounds="<<rounds<<" winning_leases="<<owners*rounds<<"\n";
  std::cout<<"CALLBACK_CANCELLATION_PASS requests="<<cancellation
           <<" stale_requests="<<stale_cancel<<" race_rounds="<<rounds<<"\n";
  std::cout<<"CALLBACK_REFERENCE_PASS issued="<<issued<<" denied="<<denied
           <<" exception_cleanup="<<exceptions<<" contention_rounds="<<rounds<<"\n";
}
