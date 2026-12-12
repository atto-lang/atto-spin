# Bounded HTML text escaping v4 (host executable reference)

Companion to the V3 native bounded builder and Spin #19 retirement proofs. This is not a change to the public Spin renderer or backend stdlib. It targets the existing text-only escape semantics: replace NUL with U+FFFD, escape ampersand, angle brackets, quotes and apostrophe, preserve other UTF-8 bytes without recursively escaping inserted entities.

The operation requires valid UTF-8 input stable for the duration of the call, disjoint from an initialized caller-owned writable span; the output-count reference must not alias the spans. It does not validate encoding or accept arbitrary raw HTML. Preflight counts encoded bytes using remaining-capacity subtraction before each addition; no output write occurs until the full length fits. The emission pass initializes exactly that prefix; neither output tail nor returned count changes on failure. No dynamic allocation occurs in escape itself, although the test harness allocates strings and the caller owns its buffer. No trailing NUL is appended. This is a synchronous two-pass reference, not concurrent, cancellable, or a claim that existing Atto strings are valid UTF-8.

## Executed local receipt

Source blob 9ddf55b459c7822cbb606380433072d35777c89d verified against local git hash-object. GCC 14.2.0, C++20, -Wall -Wextra -Werror. Optimized and ASan/UBSan (leak detection enabled) both ran successfully:
- 37,453 inputs, including exhaustive strings of length 0..5 over eight representative bytes plus four explicit cases.
- 734,332 capacity cases, from zero through exact output length plus one; checked exact bytes against independent sequential-replacement oracle, untouched tail and failure output/count preservation.
- All 1,112,064 Unicode scalars, encoded as UTF-8 and compared with that oracle.
- No sanitizer diagnostics.

Reproduce with:
```sh
c++ -std=c++20 -Wall -Wextra -Werror -O2 verification/bounded-html-escape-v4.cpp -o /tmp/spin-html-v4
/tmp/spin-html-v4
c++ -std=c++20 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer verification/bounded-html-escape-v4.cpp -o /tmp/spin-html-v4-san
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 /tmp/spin-html-v4-san
```

Arithmetic invariant: before each preflight step 0 <= need <= output.size(); acceptance requires width <= output.size()-need, so the addition is representable and preserves the invariant. On emission, stable input and identical replacement widths imply the same prefix lengths, so every write is within the preflight bound. Failure during preflight cannot alter output or written because neither has been assigned. This is a conditional argument, not a machine-code refinement proof.

Next: use a portable core byte-width policy, alloc owned bounded buffer and std text codec with verified UTF-8 and disjoint/exclusive lifetime guarantees; execute the existing Spin HTML golden fixture plus exact-capacity and failure cases on all four compilers before changing the production renderer. Guest compilation, hosted CI, real Spin execution and allocator integration remain NOT_EXECUTED.
