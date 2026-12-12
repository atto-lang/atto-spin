// Host-only C++ reference: no Atto compiler/runtime or allocator ABI claim.
#include <algorithm>
#include <array>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <iostream>
#include <memory>
#include <new>
#include <span>
#include <vector>

#ifdef NDEBUG
#error This reference test requires assertions
#endif

class Ledger {
  std::size_t limit_, live_ = 0, peak_ = 0;
public:
  explicit Ledger(std::size_t limit) : limit_(limit) {}
  Ledger(const Ledger&) = delete;
  Ledger& operator=(const Ledger&) = delete;
  std::size_t available() const { return limit_ - live_; }
  std::size_t live() const { return live_; }
  std::size_t peak() const { return peak_; }
  bool charge(std::size_t n) {
    if (n > available()) return false;
    live_ += n;
    peak_ = std::max(peak_, live_);
    return true;
  }
  void refund(std::size_t n) { assert(n <= live_); live_ -= n; }
};

// Each Block owns exactly one payload reservation; no borrowed view escapes.
class Block {
  Ledger& ledger_;
  std::unique_ptr<std::uint8_t[]> bytes_;
  std::size_t cap_ = 0;
public:
  explicit Block(Ledger& ledger) : ledger_(ledger) {}
  Block(const Block&) = delete;
  Block& operator=(const Block&) = delete;
  ~Block() { bytes_.reset(); ledger_.refund(cap_); }
  bool allocate(std::size_t n, bool fail) {
    assert(cap_ == 0 && !bytes_ && n > 0);
    if (!ledger_.charge(n)) return false;
    try {
      if (!fail) bytes_.reset(new (std::nothrow) std::uint8_t[n]);
    } catch (const std::bad_alloc&) {
      ledger_.refund(n);
      return false;
    }
    if (!bytes_) { ledger_.refund(n); return false; }
    cap_ = n;
    return true;
  }
  std::size_t capacity() const { return cap_; }
  const void* identity() const { return bytes_.get(); }
  std::uint8_t& at(std::size_t i) { assert(i < cap_); return bytes_[i]; }
  std::uint8_t at(std::size_t i) const { assert(i < cap_); return bytes_[i]; }
  void swap(Block& other) noexcept {
    assert(&ledger_ == &other.ledger_);
    bytes_.swap(other.bytes_);
    std::swap(cap_, other.cap_);
  }
};

enum class Fault { none, allocation, copy, before_commit };
class Builder {
  Ledger& ledger_;
  Block block_;
  std::size_t len_ = 0, limit_, generation_ = 0;
public:
  Builder(Ledger& ledger, std::size_t limit) : ledger_(ledger), block_(ledger), limit_(limit) {}
  std::size_t size() const { return len_; }
  std::size_t capacity() const { return block_.capacity(); }
  const void* identity() const { return block_.identity(); }
  std::size_t generation() const { return generation_; }
  std::uint8_t at(std::size_t i) const { assert(i < len_); return block_.at(i); }
  bool append(std::span<const std::uint8_t> data, Fault fault = Fault::none,
              std::size_t fail_after = static_cast<std::size_t>(-1)) {
    if (data.size() > limit_ - len_) return false;
    const auto need = len_ + data.size();
    const auto cap = capacity();
    if (need <= cap) {
      if (fault == Fault::copy || fault == Fault::before_commit || fail_after < data.size()) return false;
      for (std::size_t i = 0; i < data.size(); ++i) block_.at(len_ + i) = data[i];
      len_ = need;
      return true;
    }
    const auto available = ledger_.available();
    if (need > available) return false;
    const auto doubled = cap > limit_ - cap ? limit_ : cap + cap;
    const auto next = std::min(available, std::max(need, doubled));
    Block staged(ledger_);
    if (!staged.allocate(next, fault == Fault::allocation)) return false;
    for (std::size_t i = 0; i < len_; ++i) {
      if (i == fail_after) return false;
      staged.at(i) = block_.at(i);
    }
    if (fault == Fault::copy) return false;
    for (std::size_t i = 0; i < data.size(); ++i) {
      if (len_ + i == fail_after) return false;
      staged.at(len_ + i) = data[i];
    }
    if (fault == Fault::before_commit || fail_after == need) return false;
    if (generation_ == static_cast<std::size_t>(-1)) return false;
    block_.swap(staged);
    ++generation_;
    len_ = need;
    return true; // staged destructor retires the old allocation, then refunds.
  }
  bool scalar(std::int64_t cp, Fault fault = Fault::none) {
    if (cp < 0 || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff)) return false;
    auto u = static_cast<std::uint32_t>(cp);
    std::array<std::uint8_t, 4> b{};
    std::size_t n = 1;
    if (u <= 0x7f) b[0] = u;
    else if (u <= 0x7ff) { n=2; b[0]=0xc0|(u>>6); b[1]=0x80|(u&63); }
    else if (u <= 0xffff) { n=3; b[0]=0xe0|(u>>12); b[1]=0x80|((u>>6)&63); b[2]=0x80|(u&63); }
    else { n=4; b[0]=0xf0|(u>>18); b[1]=0x80|((u>>12)&63); b[2]=0x80|((u>>6)&63); b[3]=0x80|(u&63); }
    return append(std::span(b).first(n), fault);
  }
};

int main() {
  std::size_t cases=0, successes=0, rejected=0;
  for (std::size_t limit=0; limit<=12; ++limit)
    for (std::size_t budget=0; budget<=24; ++budget)
      for (std::size_t external=0; external<=budget; ++external)
        for (std::size_t prefix=0; prefix<=limit; ++prefix)
          for (std::size_t extra=0; extra<=limit+1; ++extra)
            for (auto fault : {Fault::none, Fault::allocation, Fault::copy, Fault::before_commit}) {
              Ledger ledger(budget);
              assert(ledger.charge(external));
              {
                Builder b(ledger, limit);
                std::vector<std::uint8_t> original(prefix, 0x41), add(extra, 0x42);
                if (!b.append(original)) { assert(ledger.live()==external); ledger.refund(external); continue; }
                auto cap=b.capacity();
                auto old_live=ledger.live();
                auto need=prefix+extra;
                bool reuse=need<=cap;
                bool feasible=need<=limit && (reuse || need<=budget-old_live);
                bool expected=feasible && fault!=Fault::copy && fault!=Fault::before_commit && (reuse || fault!=Fault::allocation);
                auto result=b.append(add,fault);
                assert(result==expected);
                assert(b.size()==(result?need:prefix));
                assert(b.size()<=b.capacity() && b.capacity()<=limit);
                assert(ledger.live()==external+b.capacity() && ledger.peak()<=budget);
                if (!result) assert(b.capacity()==cap && ledger.live()==old_live);
                for (std::size_t i=0;i<prefix;++i) assert(b.at(i)==0x41);
                if (result) for (std::size_t i=prefix;i<need;++i) assert(b.at(i)==0x42);
                ++cases; if(result) ++successes; else ++rejected;
              }
              assert(ledger.live()==external);
              ledger.refund(external);
              assert(ledger.live()==0);
            }
  // Exhaust every partial-copy cancellation point for growing owners.
  // The old buffer's physical identity, generation, bytes and exact charge
  // remain unchanged. A subsequent successful retry must publish a new
  // allocation and retire the old one; unrelated owner bytes stay intact.
  std::size_t partial=0, retry=0;
  for (std::size_t prefix=1;prefix<=12;++prefix)
    for (std::size_t extra=1;extra<=12;++extra)
      for (std::size_t other=1;other<=8;++other)
        for (std::size_t stop=0;stop<=prefix+extra;++stop) {
          Ledger ledger(64);
          {
            Builder b(ledger,32), sibling(ledger,32);
            std::vector<std::uint8_t> before(prefix,0x41), tail(extra,0x42), unrelated(other,0x5a);
            assert(b.append(before) && sibling.append(unrelated));
            const auto identity=reinterpret_cast<std::uintptr_t>(b.identity());
            const auto sibling_id=sibling.identity();
            const auto gen=b.generation(), cap=b.capacity(), live=ledger.live();
            assert(!b.append(tail,Fault::none,stop));
            assert(reinterpret_cast<std::uintptr_t>(b.identity())==identity && b.generation()==gen && b.capacity()==cap && b.size()==prefix);
            assert(ledger.live()==live && ledger.peak()<=64);
            for(std::size_t i=0;i<prefix;++i) assert(b.at(i)==0x41);
            ++partial;
            assert(b.append(tail));
            assert(reinterpret_cast<std::uintptr_t>(b.identity())!=identity && b.generation()==gen+1 && b.size()==prefix+extra);
            assert(ledger.live()==b.capacity()+sibling.capacity() && ledger.peak()<=64);
            for(std::size_t i=0;i<prefix;++i) assert(b.at(i)==0x41);
            for(std::size_t i=prefix;i<prefix+extra;++i) assert(b.at(i)==0x42);
            assert(sibling.identity()==sibling_id && sibling.size()==other);
            for(std::size_t i=0;i<other;++i) assert(sibling.at(i)==0x5a);
            ++retry;
          }
          assert(ledger.live()==0);
        }
  std::cout << "partial_copy_rollbacks=" << partial << " successful_retries=" << retry << '\n';
  // All Unicode scalar values plus surrogate rejection, independent width/round trip.
  std::size_t unicode=0, invalid=0;
  for (std::int64_t cp=0;cp<=0x10ffff;++cp) {
    Ledger ledger(4);
    Builder b(ledger,4);
    bool valid=cp<0xd800 || cp>0xdfff;
    assert(b.scalar(cp)==valid);
    if (!valid) { assert(b.size()==0 && ledger.live()==0); ++invalid; continue; }
    const std::size_t n=cp<128?1:cp<2048?2:cp<65536?3:4;
    assert(b.size()==n);
    if(n==1) assert(b.at(0)<128);
    else if(n==2) assert((b.at(0)&0xe0)==0xc0);
    else if(n==3) assert((b.at(0)&0xf0)==0xe0);
    else assert((b.at(0)&0xf8)==0xf0);
    std::uint32_t decoded=b.at(0)&(n==1?127:n==2?31:n==3?15:7);
    for(std::size_t i=1;i<n;++i) { assert((b.at(i)&0xc0)==0x80); decoded=decoded*64+(b.at(i)&63); }
    assert(decoded==static_cast<std::uint32_t>(cp));
    ++unicode;
  }
  { Ledger ledger(8); Builder b(ledger,8); assert(!b.scalar(-1)); assert(!b.scalar(0x110000)); assert(b.size()==0 && ledger.live()==0); }
  // Competing real owners, tight-budget failure, refund, then growth.
  { Ledger ledger(24); Builder a(ledger,16);
    { Builder b(ledger,16); std::array<std::uint8_t,8> eight{};
      assert(a.append(eight)); assert(b.append(eight));
      assert(!a.scalar(65)); assert(a.size()==8 && b.size()==8 && ledger.live()==16); }
    assert(ledger.live()==8); assert(a.scalar(65)); assert(a.capacity()==16 && ledger.live()==16);
    assert(ledger.peak()==24); }
  // A long sequence under a sufficient budget exercises repeated geometric growth.
  { Ledger ledger(4096); Builder b(ledger,2048); std::size_t grows=0;
    for(std::size_t i=0;i<2048;++i) { auto cap=b.capacity(); assert(b.scalar(65)); if(cap!=b.capacity()) ++grows; }
    assert(b.size()==2048 && grows==12 && ledger.peak()==3072); }
  std::cout << "cases=" << cases << " success=" << successes << " rejected=" << rejected
            << " unicode=" << unicode << " invalid=" << invalid+2 << '\n';
}
