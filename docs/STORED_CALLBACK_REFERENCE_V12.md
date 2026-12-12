# Stored callback reference V12

Host-only C++ reference for V11 ticket admission plus two-slot/two-owner exclusion, a mutex-protected transition, and lexical release on exception. Tests cover invalid certificate inputs, stale releases within one generation, wrong-owner and wrong-generation completion, busy slot replacement/removal, bounded counter exhaustion, two independent owners, and repeated two-thread contention for the same owner.

The certificate flags and owner indices are test inputs. This is not compiler effect checking, cryptographic authentication, arbitrary callback execution, Atto runtime implementation, or a proof of global concurrency refinement. The reference requires its registry to outlive scoped releases. It does not change production Java stored callback admission. Exact-head optimized/sanitizer execution is required before claiming test results.
