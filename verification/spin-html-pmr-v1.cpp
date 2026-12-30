// Host reference only: allocator-request bytes, not RSS or Atto runtime accounting.
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <iostream>
#include <limits>
#include <memory_resource>
#include <span>
#include <string_view>
#include <vector>
#ifdef NDEBUG
#error Assertions required
#endif
using Slot = std::int64_t;
using Bytes = std::pmr::vector<Slot>;
constexpr auto never = std::numeric_limits<std::size_t>::max();
struct Ledger final : std::pmr::memory_resource {
  std::size_t cap = never, live = 0, peak = 0, calls = 0, fail = never;
  void* do_allocate(std::size_t n, std::size_t a) override {
    if (calls++ == fail || n > cap - live) throw std::bad_alloc();
    auto p = std::pmr::new_delete_resource()->allocate(n,a);
    live += n; peak = std::max(peak,live); return p;
  }
  void do_deallocate(void* p, std::size_t n, std::size_t a) override {
    assert(n <= live);
    std::pmr::new_delete_resource()->deallocate(p,n,a); live -= n;
  }
  bool do_is_equal(const std::pmr::memory_resource& other) const noexcept override {
    return this == &other;
  }
};
static std::string_view escaped(Slot b) {
  switch(b) {
    case 0: return "\xef\xbf\xbd";
    case 38: return "&amp;";
    case 60: return "&lt;";
    case 62: return "&gt;";
    case 34: return "&quot;";
    case 39: return "&#39;";
    default: return {};
  }
}
// Valid UTF-8 input assumed. Always stage; fail at each actual allocation or write.
static bool append(Bytes& out, std::span<const Slot> input, std::size_t stop = never) {
  try {
    Bytes staged(out.get_allocator());
    std::size_t writes=0;
    auto put=[&](Slot b) { if(writes++ == stop) return false; staged.push_back(b); return true; };
    for(auto b:out) if(!put(b)) return false;
    for(auto b:input) {
      auto e=escaped(b);
      if(e.empty()) { if(!put(b)) return false; }
      else for(unsigned char c:e) if(!put(c)) return false;
    }
    if(writes==stop) return false;
    out.swap(staged); return true;
  } catch(const std::bad_alloc&) { return false; }
}
int main() {
  const std::vector<Slot> input{0,38,60,62,34,39,240,159,152,128};
  const std::vector<Slot> expected{65,66,239,191,189,38,97,109,112,59,38,108,116,59,38,103,116,59,38,113,117,111,116,59,38,35,51,57,59,240,159,152,128};
  std::size_t peak=0, allocations=0, base=0, failures=0, retries=0;
  auto run=[&](std::size_t cap,std::size_t fail,std::size_t stop,bool success) {
    Ledger ledger;
    {
      Bytes out({65,66},&ledger), sibling({90,91,92},&ledger);
      const auto* id=out.data(); const auto* sid=sibling.data();
      const auto oldcap=out.capacity(), oldlive=ledger.live;
      ledger.calls=0; ledger.fail=fail; ledger.cap=cap; ledger.peak=ledger.live;
      assert(cap>=oldlive);
      assert(append(out,input,stop)==success);
      assert(sibling.data()==sid && sibling.size()==3 && sibling[0]==90 && sibling[1]==91 && sibling[2]==92);
      assert(ledger.peak<=cap && ledger.live==(out.capacity()+sibling.capacity())*sizeof(Slot));
      if(success) {
        assert(std::equal(out.begin(),out.end(),expected.begin(),expected.end()));
        peak=ledger.peak; allocations=ledger.calls; base=oldlive;
      } else {
        assert(out.data()==id && out.capacity()==oldcap && out.size()==2 && out[0]==65 && out[1]==66 && ledger.live==oldlive);
        ++failures;
        ledger.fail=never; ledger.cap=never;
        assert(append(out,input));
        assert(std::equal(out.begin(),out.end(),expected.begin(),expected.end()));
        ++retries;
      }
    }
    assert(ledger.live==0);
  };
  run(never,never,never,true);
  const auto measured_peak=peak, measured_calls=allocations;
  for(std::size_t n=0;n<measured_calls;++n) run(never,n,never,false);
  for(std::size_t n=0;n<=expected.size();++n) run(never,never,n,false);
  for(std::size_t cap=base;cap<measured_peak;++cap) run(cap,never,never,false);
  run(measured_peak,never,never,true);
  std::cout<<"allocation_sites="<<measured_calls<<" write_checkpoints="<<expected.size()+1<<" peak_requested_bytes="<<measured_peak<<" failed_transactions="<<failures<<" successful_retries="<<retries<<'\n';
}
