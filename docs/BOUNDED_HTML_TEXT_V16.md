# Bounded HTML text append candidate V16

Native Atto candidate separate from the current String renderer. Read-borrowed UTF-8 octets, full preflight, old+staged logical octet-slot accounting, and explicit take! publication only after a length check. False preserves the receiver. Empty input is a no-op if configuration is valid.

This bounds logical octet slots, NOT physical allocation capacity, Array<int> element size, allocator overhead, GC or RSS. OOM propagation and cleanup are unqualified. Synchronous, not streaming or hard-real-time. No mutable byte views or raw HTML input. Input must be stable during the call. Repeated append copies existing bytes; amortized growth requires actual owned reserve.

Guest tests cover exact output, malformed input, Unicode, logical and transient limits, rejection preservation and empty input. The standard Spin spec-tip Java replay builds the compiler recorded in `JAVA_SPEC_TIP_REF`. It runs the linked scalar, UTF-8, ownership, suspended-condition and HTTP compiler tests, then executes the bounded HTML guest and the Spin HTTP regressions.

The allocation formal workflow checks the SMT arithmetic model and budget invariants, runs the UTF-8 partition model, and exercises host allocation failures in the C++ reference model under sanitizers. These checks cover the models and reference implementation. The Java replay supplies the guest execution evidence.

Next: actual allocator-owned octet storage, verified capacity receipts and failure injection, bounded HTTP streaming and independent backend qualification.

The compiler pin combines the merged alloc/string repair from [Java #3593](https://github.com/atto-lang/atto-source.java/pull/3593) with the HTTP dispatch changes from [Java #3596](https://github.com/atto-lang/atto-source.java/pull/3596).
