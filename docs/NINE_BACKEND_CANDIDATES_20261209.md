# Nine-backend candidate baseline and middleware lifetime boundary

Observed main and candidate commits are fixed in verification/compiler-candidates-v1.tsv. This is a discovery snapshot, not a capability table; BACKENDS.json remains historical. Eight sibling main heads are observed but no guest execution on them is claimed. Java selects existing #3405 test-only repair, not a fork of the runtime.

Actual replay #13 (Spin fd4eb54c86f49059365c45f1eb2363d5f624316d, run 48329356914) cleanly built Java candidate 0450e92d2a6c6f86fb574e83b72f9eef9d4b1d50 and failed the first check of examples/mixed.atto with E_LIFETIME at Application.middleware. No HTTP guest executed. The rejection comes from OwnershipChecker.rejectBorrowedFields checking nested types, not from a proven runtime dangling reference.

Parity obligations for middleware before changing the compiler or Spin API:
- Distinguish an invocation-scoped formal loan in a callable signature from a loan retained in closure capture storage. A signature alone grants no escape permission.
- Require checked exclusive access for middleware that mutates headers/response state, never downgrade a write to readonly or relax the generic nested borrow prohibition.
- Positive candidate: capture-free owned callable, invoked with a fresh call-scoped loan, whose result carries no loan.
- Negative candidates: actual capture of an escaping loan, borrow-bearing stored return or aggregate, mutation through readonly loan, suspension with an ordinary live loan, and invocation after ownership transfer. Reject deterministically; preserve pre-existing static borrow tests.
- Require actual guest execution for the positive case and typed rejection for negative cases before promoting a backend. If a backend lacks the hosted API, preserve unsupported status. Do not change capability rules solely to make Spin compile.

Existing four-backend replay adapter protocol from #7 remains the initial qualification path. Rust, Wasm, JS, Forge and Wasmtime adapters and hosted server capability still require review; a host-only model is not backend execution. The new workflow runs the request-lifecycle finite-state model on exact head independently of the compiler build; no semantic lowering correspondence is certified.
