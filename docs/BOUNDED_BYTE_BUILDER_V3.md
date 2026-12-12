# Native bounded byte builder V3 — executable host reference

This is a real C++20 allocation/copy/commit implementation and test harness, not an Atto runtime implementation. It extends Spin #20's capacity model and the four backend candidates (Java #3432, LLVM #1969, Cranelift #819, .NET #947). It deliberately does not bypass the missing compiler-owned reserve and OwnedBytes primitives or change the Spin application.

The single-threaded reference accounts for simultaneous old/new requested payload bytes plus unrelated live charges. Each block owns its reservation and refunds after deallocation. It checks arithmetic before addition, stages a replacement buffer, copies the prefix and suffix, publishes with a nonthrowing swap, and retires the old buffer. Rejected or fault-injected growth preserves logical length, capacity, payload and live charges; the peak charge can legitimately increase during a rolled-back attempt. Reuse needs no new allocation. There is no escaping borrowed view. UTF-8 scalar append stages up to four stack bytes, rejects invalid Unicode scalar values and appends in one operation. The allocator exception handler refunds failed reservations.

## Actual local execution

Source blob df54dd221e575d6a55b7151f50afe87f0daec5f1 (verified against local git hash-object). GCC 14.2.0, C++20, -Wall -Wextra -Werror. Both the optimized build and the ASan/UBSan build executed successfully:
- 821548 admitted-prefix allocation/fault scenarios: 95095 successful and 726453 rejected second appends; separate initially rejected prefixes checked but not included in this census.
- All 1112064 valid Unicode scalars round-tripped with canonical width and byte prefixes; 2050 invalid scalars rejected (surrogates plus -1 and 0x110000).
- Competing owners and subsequent refund/retry, and 2048 sequential byte appends with 12 growth events and peak requested payload charge 3072.
- ASan with leak detection and UBSan enabled, no diagnostics.

Reproduce from the repository root:
```sh
c++ -std=c++20 -Wall -Wextra -Werror -O2 verification/bounded-byte-builder-v3.cpp -o /tmp/spin-buffer-v3
/tmp/spin-buffer-v3
c++ -std=c++20 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer verification/bounded-byte-builder-v3.cpp -o /tmp/spin-buffer-v3-san
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 /tmp/spin-buffer-v3-san
```

Separate SMT-LIB charge-conservation model blob 4899eff705743bf073aaf2da4309c82f6ddd53aa: Z3 4.13.3.0 C-library execution returned five UNSAT counterexample queries and two SAT negative witnesses (ignoring unrelated charges; refunding old capacity before allocation). This proves the arithmetic model, not a C++ or Atto program refinement. Replay with z3 verification/buffer-ledger-v3.smt2 and compare with the expected transcript.

## Scope and limitations

No concurrent access or cancellation, allocator overhead, physical RSS, OS overcommit, allocator metadata, or arbitrary source span validity is modeled; the input span must be valid throughout the synchronous append. Fault injection simulates allocation and staged-copy/precommit failure, not a real OS OOM. The ledger must outlive all blocks. Payload peak is not process memory. No timing, throughput, amortized bound under arbitrary budget changes, native Atto ABI, runtime safety proof, or zero-GC certification. The tests use real native host allocations, not compiled Atto code. Production integration needs authenticated owner leases, actual allocator receipts and exclusive mutation guarantees; use the existing lifecycle proofs for delayed reclamation. All four backend guest results and hosted CI remain NOT_EXECUTED at the time of local testing.
