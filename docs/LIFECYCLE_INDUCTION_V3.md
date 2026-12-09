# Symbolic lifecycle induction v3

Executed locally with libz3: 12 UNSAT obligations and 5 SAT mutation controls. Exact candidate CI is pending. The solver checks initial state and each atomic transition under symbolic nonnegative capacity, hook and generation bounds. Other requests contribute unchanged disjoint queued and active counts bounded by N-1. This is a one-slot compositional abstraction, not a proof of implementation atomicity, memory ordering, liveness, fairness, resource allocator correctness or compiled backend correspondence. Stuttering is allowed. Negative controls demonstrate satisfiable violations if admission or settlement guards are removed. All nine backends remain unqualified until compiler and runtime traces establish correspondence. V1/V2 remain independent executable bounded checks.

Run bash scripts/verify-lifecycle-induction.sh with Z3 installed. Exact named outcomes are checked, including no unexpected output; solver version recorded.
