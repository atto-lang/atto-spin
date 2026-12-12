# Bounded HTML text append candidate V16

Native Atto candidate separate from the current String renderer. Read-borrowed UTF-8 octets, full preflight, old+staged logical octet-slot accounting, and explicit take! publication only after a length check. False preserves the receiver. Empty input is a no-op if configuration is valid.

This bounds logical octet slots, NOT physical allocation capacity, Array<int> element size, allocator overhead, GC or RSS. OOM propagation and cleanup are unqualified. Synchronous, not streaming or hard-real-time. No mutable byte views or raw HTML input. Input must be stable during the call. Repeated append copies existing bytes; amortized growth requires actual owned reserve.

Guest tests cover exact output, malformed input, Unicode, logical/transient limits, rejection preservation and empty input. Java #3590 has merged with scoped JUnit and all four linked scalar fixtures passing. Full Spin replay still requires the separate alloc/string repair (#3593) and HTTP telemetry compatibility. Until the pin is updated, the new guest gate fails closed. No change to shipped HTML or legacy .ores.

SMT arithmetic model executed locally via libz3.so.4: three UNSAT counterexample queries, three SAT controls. Git blob 70133a47793892a967896d4ccda2c53314ffa234. Not a guest refinement or allocator proof. Hosted formal/lifecycle/provenance gates passed. Guest replay failed at the existing alloc/string external method declaration; physical storage and guest append remain unqualified.

Next: actual allocator-owned octet storage, verified capacity receipts and failure injection, bounded HTTP streaming and independent backend qualification.

The separate candidate workflow now builds exact Java #3593 31e131b319944080188d7d8708ebc20c106407bd (includes merged #3590/#3591), checks scalar, ownership and UTF-8 JUnit reports, then executes bounded text directly before the full HTTP regression. Default compiler pin unchanged. Candidate results pending.
