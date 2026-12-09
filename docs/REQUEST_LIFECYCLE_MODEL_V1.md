# Request lifecycle model v1

Status: executed host-only finite-state model; compiled guest correspondence NOT_EXECUTED.

Exhaustive reachable-state exploration from an admitted supervisor-owned request. Two middleware hooks, three reuse generations, queued transfer to framework or handler, actor claim, response/cancellation, terminal retirement. Every action is tried at every reachable state, including inapplicable actions, stale generation actions, and repeated settlement. No assumption of eventual progress.

Results from executing the authored model in a JavaScript environment: {"states":45,"transitions":540,"noChange":453,"negativeControls":4,"generations":3,"maxHooks":2}.
Four negative controls: stale generation claim, late middleware execution, duplicate response settlement, reuse before retirement. All are detected by invariants.

Scope limits: abstract single-exchange model; no concurrency interleaving of multiple live requests, actual HTTP transport, atomics, real actor scheduling, memory ordering, resource quotas or liveness proof. Do not claim backend conformance from this result. Existing bounded-buffer model in #7 remains independent.

Run: node verification/request-lifecycle-model-v1.mjs

Cross-backend obligation: compare observable traces from real Atto guests/runtime on Java, Rust, LLVM, Cranelift, .NET, Wasm and JS when their hosted HTTP surfaces exist. Map admitted request, transfer, claim, respond, cancel and retire to the abstract events; prove generation and owner preservation across lowering before publishing a parity receipt. Unsupported hosted APIs remain unsupported. Retain actual HTTP integration tests; this model does not replace them.
