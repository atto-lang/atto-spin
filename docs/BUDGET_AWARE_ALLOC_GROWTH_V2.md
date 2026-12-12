# Budget-aware alloc growth v2 (candidate)

Related: Spin #7 bounded-buffer policy v1, #17 lifecycle induction, #19 allocation retirement. This is a separate arithmetic contract: no changes to cancellation/retirement, HTTP source, or existing alloc APIs. Stacked on #18 to preserve the current Java replay and ownership migration.

Audit: Java stdlib/alloc/capacity_plan.atto starts at capacity 8; .NET equivalent starts at 16; Cranelift alloc/vec.atto has a different policy. These are not necessarily semantic incompatibilities, but cannot be treated as identical allocation behavior. LLVM's int_buffer.atto is not a common reserve contract. V2 retains geometric growth when possible, but caps the preferred capacity by remaining transient budget. V1 could reject feasible growth when the entire preferred capacity did not fit.

Precondition: 0 <= len <= cap <= limit <= INT64_MAX and cap <= budget <= INT64_MAX; extra is nonnegative signed i64. Reject invalid states. Check extra <= limit-len before adding; reuse when need <= cap. Otherwise available=budget-cap, reject if need>available, and choose min(available,max(need,min(limit,2*cap))) with guarded doubling. Return -1 for invalid/unadmitted state. No actual allocation is performed.

The model assumes a byte budget inclusive of the old and new buffers, excluding allocator metadata, other live allocations and concurrency. This contract is for allocate-copy-commit growth, not in-place realloc. Allocator callers must account for all other charges separately. Under a tight budget, geometric growth can be clipped; amortized constant-time append is not guaranteed for arbitrary budget changes. Allocation failure, cancellation, aliases, physical allocator overhead and compiler refinement require separate implementation proofs.

## Executed solver receipt

Z3 4.13.3.0 executed the exact SMT-LIB source through its C library in the local environment. Git blob: c4d33f9fa2183d2484cb24276dc11cd26f4cfb57. Ten negated arithmetic properties UNSAT, three intentionally unsafe-policy witnesses SAT. This is unbounded mathematical integer reasoning over signed-i64 constrained inputs, not a machine-code or allocator refinement proof.

Reproduce with `z3 verification/budget-growth-v2.smt2 | diff - verification/budget-growth-v2.expected`. A solver failure, unexpected output, or unknown is not a pass. The self-contained `tests/budget_growth_v2.atto` contains 16 portable candidate assertions (exit zero on success). Guest execution on Java, LLVM, Cranelift and .NET is NOT_EXECUTED. The guest fixture is not yet an installed stdlib API.

Next: compile/execute the exact same fixture across all four backends, agree the public API with atto-common-source and backend maintainers, then bind real allocation and copy/commit operations to the proven arithmetic and independently verified lifecycle. No support metadata promotion.

Current profile: execute the standalone scalar guest and require its golden marker. The four linked-library fixtures retain their exact historical blobs and explicitly reported missing-module blockers; no linked execution claim on the current Java pin.
