# Bounded fixture partition equivalence v9

The original 22- and 31-guard fixtures were split into chained routines with at most eight guards each. All original guard source lines and failure indices are preserved in order. The final helper returns zero; each previous helper tail returns the next helper result.

The SMT abstraction treats each guard as an arbitrary Boolean failure flag. It proves identical first-failure results for every flag vector, no nonzero result when every guard passes, and no zero result when any guard fails, with two SAT controls for each fixture. Local Z3 4.13.3.0 executed six UNSAT and four SAT queries in order. Exact proof blob: 10a318e37a2f71b1927a7c9f2d0bbd23b95d5d24. The V8 rollback proof blob da567e7ee6a6d99d1463adec2d8b06ae77669e3f was independently rerun with seven UNSAT and three SAT.

Scope: mathematical equivalence of first-failure selection, assuming identical guard outcomes; not compiler lowering, trap behavior, timing, physical allocation or HTTP verification. Native exact-head runs are required independently.

New bounded fixture blobs:
- alloc-budget-growth-monotonic-v6.atto: 9497d11b3d5e96ecf514d69ce2253a181565019e
- html-text-width-v1.atto: 804bde4bbfa617868971123d3e7718b1e4e38bca
