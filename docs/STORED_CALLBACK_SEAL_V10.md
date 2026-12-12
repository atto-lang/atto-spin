# Stored callback seal V10 — candidate protocol, not implementation

One immutable verified callable occupies a registry slot. Each install, replacement or removal advances its bounded generation. An invocation must present the matching generation, an explicit exclusive loan request and an uncontended owner. Replacement/removal is prohibited while an invocation is active. Completion must match the active generation. Denial leaves the modeled slot unchanged.

The model checks eight counterexamples (UNSAT) and four reachability controls (SAT), executed locally against libz3. The seal assumes a separately proved capture-free, nonparking callable with no escaping loan result. It does not prove those compiler effects, actual code identity, authentication, allocation, or concurrent atomicity.

**Important limitation:** the abstract release event identifies the slot generation, not a unique per-invocation ticket. A stale completion from an earlier invocation within the same generation is not distinguished by this model. An implementation must bind release to a unique invocation identity or an unforgeable lexical lease, and prove that refinement before admitting stored middleware. Owner availability is also an input premise, not a global multi-owner exclusion proof.

Java's existing broad nested-borrow storage rejection remains intact. The locally qualified direct scalar-write callback is a narrower case. Future compiler work must preserve callable identity and effect evidence through container storage/retrieval, reject opaque or mutable aliases, verify a non-escaping result, and prove release on all exceptional exits. Do not substitute a type-shape exemption for a checked effect certificate.
