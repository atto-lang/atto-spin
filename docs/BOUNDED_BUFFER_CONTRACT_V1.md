# Bounded buffer admission and failure atomicity (reference model)

A proposed shared alloc contract for Java, LLVM, Cranelift and .NET. This is a host-executed bounded model, not a production implementation, allocator proof or Atto guest receipt.

State: 0 <= len <= cap <= limit <= INT64_MAX; budget accounts for all simultaneously live old/new buffer bytes. Model units are bytes (allocator overhead is outside this abstraction). Input append count is nonnegative. Failed admission or failed allocation must leave the old buffer unchanged; successful growth commits only after all copies complete. An append that fits needs no new allocation.

Growth:
1. Reject if extra > limit - len, before computing len + extra.
2. If need <= cap, reuse storage.
3. Otherwise compute doubled = min(limit, 2*cap) using cap > limit-cap to avoid overflow. next = max(need,doubled).
4. Reject if next > budget - cap, before allocating; old and new allocations can coexist.
5. Allocate and populate new storage, then commit and retire old storage.

Inductive arithmetic argument: valid prestate implies limit-len and limit-cap are nonnegative. Step 1 gives need <= limit. When doubling is taken, cap <= limit-cap implies cap+cap <= limit. Thus both need and doubled are within limit, as is next. Step 4 implies cap+next <= budget without overflowing. Reuse leaves cap unchanged. Failure returns the unchanged state; on success len becomes need and prior data is preserved. This argument is conditional on the allocator and copy/commit implementation obeying the transition contract. It does not prove allocator internals, concurrent readers, stale aliases, UTF-8 codec correctness, or runtime cleanup.

Run: node verification/bounded-buffer-model-v1.mjs

Executed model: 492252 transitions, 202830 successes, 289422 rejections, 240 signed-i64 boundary inputs, 3/3 deliberately defective transitions detected. Enumeration covers limits 0..16, all admitted cap/len pairs, append counts 0..limit+1, budgets cap..2*limit and both allocation outcomes. BigInt boundary tests are selected cases, not an exhaustive 64-bit search. The model's content oracle uses symbolic appended bytes. No production core/alloc/std support is promoted.

Next: map the same contract onto each compiler's production allocator, checked arithmetic and ownership API; add real guest tests for OOM, append, cancellation, exact byte counts and allocator peak; independently verify actual implementation against the model. Avoid the current per-scalar full-buffer copy in alloc/string. Keep transient budget separate from final capacity.
