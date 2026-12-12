# Portable scalar corpus and short-circuit model V15

This directory retains the exact four ordered source fixtures already executed on the Java, LLVM, Cranelift and .NET compatibility paths. The sources retain historical then/fi early-return syntax. Strict Java source parsing has different value-arm semantics; do not relabel an expression statement as a return. Strict standalone qualification must either explicitly preserve compatibility-mode AST semantics through checked linked lowering or introduce a separately verified canonical source migration.

Fixture Git blobs:
- alloc-budget-growth-v2.atto: 4ff3e11741a64702bc8f6000240e1976339f7ca5
- alloc-budget-growth-monotonic-v6.atto: b776a348aecf3d3c0551e00a2e4eda4dd66f9173
- html-text-width-v1.atto: 151ac4167d435b89888e57fddcda38d8dcf5f2e1
- escape-reserve-composition-v7.atto: 29679fb2a0a22710a583455f8d42ab484f35b24a

The V15 model abstracts left/right evaluation results, overflow/division faults, the short-circuit predicate, and failure-atomic publication of a scalar result. Expected six UNSAT and three SAT controls; requires independent solver execution. The model does not prove actual compiler lowering, instruction traces or module linkage.

## Current Java supported-profile gate

The four original fixture blobs remain unchanged. At Java pin `59ae3089fa4b349c35e56d83994dfdf1a64aacf5`, actual checks reject the missing compiler-owned `atto.alloc/budget_growth_v2` and `atto.core/utf8_width_v1` imports. The replay checks each path and exact missing-module diagnostic at this pin, reports `LINKED_GUEST_BLOCKED_NOT_EXECUTED`, and never includes those programs in the successful server/scalar count. Other pins or backends must check and execute these positive fixtures; no generic rejection is accepted. The standalone arithmetic fixture is separately required to execute and emit its golden marker. Formal/reference evidence is not stdlib linkage or native allocation evidence.
