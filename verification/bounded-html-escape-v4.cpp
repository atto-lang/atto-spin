// Host reference only; input must be valid UTF-8 and disjoint from output.
#include <algorithm>
#include <array>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <iostream>
#include <span>
#include <string>
#include <string_view>

#ifdef NDEBUG
#error Assertions required
#endif

static std::string_view replacement(unsigned char b) noexcept {
  switch (b) {
    case 0: return "\xef\xbf\xbd";
    case '&': return "&amp;";
    case '<': return "&lt;";
    case '>': return "&gt;";
    case '"': return "&quot;";
    case '\'': return "&#39;";
    default: return {};
  }
}

// Preflight before touching output. On failure, both output and written stay
// unchanged. On success, exactly written bytes are initialized; no terminator.
static bool escape(std::string_view input, std::span<char> output,
                   std::size_t& written) noexcept {
  std::size_t need = 0;
  for (unsigned char b : input) {
    const auto r = replacement(b);
    const std::size_t width = r.empty() ? 1 : r.size();
    if (width > output.size() - need) return false;
    need += width;
  }
  std::size_t pos = 0;
  for (unsigned char b : input) {
    const auto r = replacement(b);
    if (r.empty()) output[pos++] = static_cast<char>(b);
    else for (char c : r) output[pos++] = c;
  }
  written = pos;
  return true;
}

// Independent oracle: sequential replacements (ampersand first).
static std::string oracle(std::string s) {
  for (auto [from, to] : std::array<std::pair<std::string_view, std::string_view>,6>{{
    {std::string_view("\0",1),"\xef\xbf\xbd"}, {"&","&amp;"}, {"<","&lt;"},
    {">","&gt;"}, {"\"","&quot;"}, {"'","&#39;"}}}) {
    std::size_t i=0;
    while ((i=s.find(from,i))!=std::string::npos) { s.replace(i,from.size(),to); i+=to.size(); }
  }
  return s;
}

static std::size_t check(std::string_view in) {
  const auto expected=oracle(std::string(in));
  std::size_t count=0;
  for(std::size_t cap=0;cap<=expected.size()+1;++cap) {
    std::string output(expected.size()+2,'!');
    std::size_t written=123456;
    const bool ok=escape(in,std::span(output).first(cap),written);
    assert(ok==(cap>=expected.size()));
    if(ok) { assert(written==expected.size()); assert(output.substr(0,written)==expected); }
    else assert(written==123456);
    const auto start=ok?written:0;
    assert(std::all_of(output.begin()+static_cast<std::ptrdiff_t>(start),output.end(),[](char c){return c=='!';}));
    ++count;
  }
  return count;
}

int main() {
  // The byte alphabet includes all six transformations plus ordinary ASCII.
  constexpr std::array<char,8> alphabet={0,'&','<','>','"','\'','a','!'};
  std::size_t cases=0,inputs=0;
  std::string value;
  auto visit=[&](auto&& self,int remaining)->void {
    cases+=check(value); ++inputs;
    if(remaining==0)return;
    for(char c:alphabet){value.push_back(c);self(self,remaining-1);value.pop_back();}
  };
  visit(visit,5);
  for(auto s:{std::string_view("&amp;"),std::string_view("</div><script>"),std::string_view("é😀中"),std::string_view("a\0&",3)}){cases+=check(s);++inputs;}
  // Every Unicode scalar, independently encoded by byte construction.
  std::size_t scalars=0;
  for(std::uint32_t u=0;u<=0x10ffff;++u){
    if(u>=0xd800&&u<=0xdfff)continue;
    std::string s;
    auto add=[&](std::uint32_t b){s.push_back(static_cast<char>(b));};
    if(u<0x80)add(u);
    else if(u<0x800){add(0xc0|(u>>6));add(0x80|(u&63));}
    else if(u<0x10000){add(0xe0|(u>>12));add(0x80|((u>>6)&63));add(0x80|(u&63));}
    else {add(0xf0|(u>>18));add(0x80|((u>>12)&63));add(0x80|((u>>6)&63));add(0x80|(u&63));}
    std::array<char,6> out{};std::size_t n=0;
    const auto expected=oracle(s);
    assert(escape(s,out,n)&&n==expected.size()&&std::string_view(out.data(),n)==expected);
    ++scalars;
  }
  std::cout<<"inputs="<<inputs<<" capacity_cases="<<cases<<" unicode_scalars="<<scalars<<'\n';
}
