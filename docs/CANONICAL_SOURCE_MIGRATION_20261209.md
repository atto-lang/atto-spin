# Canonical source syntax migration — candidate 2026-12-09

Status: NOT_EXECUTED. Stacked on the pinned spec-tip replay (#8), which itself uses #7.

Source changes intentionally limited to reviewed spelling substitutions: explicit ownership call-site aliases, local rebinding and counted-loop updates, suspending entrypoint declarations. Existing legacy .ores fixtures are unchanged. The canonical source is the .atto file, not a generated legacy copy.

Spec references (fixed to the target in SPEC_TIP_REF):
- ownership-vocabulary-v1: borrow! / borrow! mut preserve loan rights; no new implicit ownership transfers.
- spec/27-implicit-const-and-const-mut.md: explicit set for existing reassignable local bindings.
- spec/27-loops-and-iteration.md: counted-loop increment form.
- language/hosted-async-http-fs-v1.md: susp fnc and await; no implicit authority from effect annotations.

Inventory of reviewed changed source files:
- examples/mixed.atto: 4 borrow aliases, 0 local updates, 1 entrypoints
- examples/render.atto: 11 borrow aliases, 0 local updates, 1 entrypoints
- src/render/html.atto: 17 borrow aliases, 1 local updates, 0 entrypoints
- src/spin.atto: 11 borrow aliases, 6 local updates, 0 entrypoints
- tests/html_render.atto: 9 borrow aliases, 0 local updates, 0 entrypoints
- tests/load-server.atto: 2 borrow aliases, 0 local updates, 1 entrypoints
- tests/pooled-server.atto: 2 borrow aliases, 0 local updates, 1 entrypoints
- tests/profiled-concurrent-server.atto: 2 borrow aliases, 0 local updates, 1 entrypoints
- tests/profiled-pooled-server.atto: 2 borrow aliases, 0 local updates, 1 entrypoints
- tests/server.atto: 14 borrow aliases, 0 local updates, 1 entrypoints
- tests/sustained-pool-server.atto: 4 borrow aliases, 0 local updates, 1 entrypoints

Do not substitute field writes or constructor assignments with set. Do not automatically translate borrowing formals into consuming ones. Keep rt cooperate unchanged until its independent scheduler contract is verified. Further work: audit constructor ownership and receiver mutation against implicit-argument-borrow-v1; verify all fields initialize exactly once; migrate imports and server capability API only after identifying a supported current backend ABI. No proposed syntax or API is claimed to execute yet.

Qualification: run bash scripts/replay-spec-tip-java.sh CLEAN_JAVA_CHECKOUT. Require the unchanged builder, HTML, router, HTTP and full source-inventory checks. Explicitly check guest return/exception behavior, actor lifecycle, read/write borrow rights and loop zero/one/many-iteration behavior. No suppression, fixture removal or fallback to old syntax to fabricate a pass. If the compiler rejects canonical forms, record the diagnostic and open a compiler parity follow-up. Existing test expectations and benchmark receipts remain historical until rerun.
