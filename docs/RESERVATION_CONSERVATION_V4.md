# Reservation credit conservation v4

Independent host-only lane on main, deliberately not dependent on the migration stack or a guest compiler. Local execution: 124 reachable states, 3968 transitions, 1984 stale-generation checks, five detected mutation controls. Separate reservation and publication, allocation failure, cancellation, actor credit, terminal settlement and generation reuse. Two slots, two generations, one queue credit, one actor credit. All transitions atomic in the abstract model. No fairness, native runtime, compiler lowering, memory ordering or backend qualification claim. Exact new CI head pending. Run node verification/reservation-conservation-v4.mjs. Follow-up requires actual runtime trace correspondence and parameterized induction.

This complements Spin #16/#17; it does not supersede their hook and symbolic lifecycle checks. The independent scope allows review without waiting for the Java middleware migration.
