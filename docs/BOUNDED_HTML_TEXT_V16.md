# Bounded HTML text append candidate V16

Native Atto candidate separate from the current String renderer. Read-borrowed UTF-8 octets, full preflight, old+staged logical octet-slot accounting, and explicit take! publication only after a length check. False preserves the receiver. Empty input is a no-op if configuration is valid.

This bounds logical octet slots, NOT physical allocation capacity, Array<int> element size, allocator overhead, GC or RSS. OOM propagation and cleanup are unqualified. Synchronous, not streaming or hard-real-time. No mutable byte views or raw HTML input. Input must be stable during the call. Repeated append copies existing bytes; amortized growth requires actual owned reserve.

Guest tests cover exact output, malformed input, Unicode, logical/transient limits, rejection preservation and empty input. Actual std width module requires Java #3590 or equivalent backend. Until the pin is updated, the new guest gate fails closed. No change to shipped HTML or legacy .ores.

SMT arithmetic model executed locally via libz3.so.4: three UNSAT counterexample queries, three SAT controls. Git blob 70133a47793892a967896d4ccda2c53314ffa234. Not a guest refinement or allocator proof. Guest and hosted CI NOT_EXECUTED.

Next: actual allocator-owned octet storage, verified capacity receipts and failure injection, bounded HTTP streaming and independent backend qualification.

The separate `upstream-scalar-candidate.yml` workflow builds exact Java #3590 candidate 38d7691d090051887c4df16c82fcd83f5327799f and runs its actual JUnit module tests followed by Spin guest replay. This is an explicit candidate replay, not a main pin update or an assertion that #3590 is merged. Default pin remains unchanged.
