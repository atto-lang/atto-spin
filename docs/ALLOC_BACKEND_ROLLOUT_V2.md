# Backend alloc policy rollout and branch refinement

Spin #20's budget-aware growth policy has been forward-ported as a backend-owned pure module, using immutable locals and early return guards. Each proposed module is exercised by a fixture importing atto.alloc/budget_growth_v2 rather than duplicating the implementation.

- Java: https://github.com/atto-lang/atto-source.java/pull/3432
- LLVM: https://github.com/atto-lang/atto-source.llvm/pull/1969
- Cranelift: https://github.com/atto-lang/atto-source.cranelift/pull/819
- .NET: https://github.com/atto-lang/atto-source.net/pull/947

Local Z3 4.13.3.0 executed verification/budget-growth-branch-refinement-v2.smt2, Git blob e4e20a33b12d7884028ba60622f6330032c01b76. Result: six UNSAT counterexample queries, one SAT negative witness. Checks: equivalence over all signed-i64 argument values, guarded subtraction, guarded addition, guarded doubling, returned capacity and transient charge. This is mathematical branch-model equivalence, not verification of actual machine instructions. Reproduce with z3 and compare to the expected transcript.

Separately executed host JS branch mirror against independent BigInt formula: 998816 combinations, 50141 admitted, 948675 rejected, plus 16/16 original explicit fixture expectations. Model enumeration can be repeated with node verification/budget-growth-branch-model-v2.mjs. No actual compiler or allocator was run. All backend guest execution remains NOT_EXECUTED. Integration with production alloc reserve/append, actual module resolution, and HTTP tests are outstanding.
