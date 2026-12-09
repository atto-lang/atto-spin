# Canonical compiler entrypoint probes

These are diagnostic commands, not backend acceptance. The CLI shapes were checked against the canonical compiler source: Java OresMain.java, LLVM src/main.rs and ci/test_native_aot.sh, Cranelift src/main.rs, and .NET compiler/Ores.Net.Compiler/Program.cs.

- Java: build the reviewed clean checkout with JDK 25 and Maven (clean package plus dependency:build-classpath with target/classpath.txt). Export SPIN_JAVA_CHECKOUT and SPIN_JAVA_SHA. The executable scripts/adapters/java-candidate.sh passes through the existing server and network flags unchanged. Its caller is responsible for fresh build and dependency provenance. The legacy SOURCE_REF is unchanged.
- LLVM: build the Rust-hosted atto-llvm executable using the source-owned native AOT build instructions. Probe emits LLVM IR to a temporary directory and requires a nonempty output. This is not native linkage or guest execution.
- Cranelift: build the documented orescranelift / attoc-cranelift executable. Probe uses the check subcommand.
- .NET: use a freshly built executable launcher for Ores.Net.Compiler with the check subcommand. Its module-aware mode may be necessary for Spin; the simple check is a diagnostic first pass, not an import-support verdict.

Run bash scripts/probe-compiler-entrypoints.sh BACKEND /absolute/compiler-launcher. It checks all ten current program entrypoints, collects every compiler failure rather than stopping at the first, and never runs a guest. The diagnostic launcher is trusted input; source provenance is not certified by this script. Use the candidate replay runner for actual Java integration, with SPIN_JAVA_CHECKOUT and SPIN_JAVA_SHA matching its compiler directory and SHA. The router's legacy pin checks may still block a canonical replay; reconcile those pins separately with exact evidence.

Do not adapt LLVM, Cranelift or .NET by discarding --allow-net or --platform=server. Their real runtime adapters need an equivalent enforced capability interface and executable HTTP/actor semantics first.

## Alloc audit

Java, Cranelift and .NET stdlib/alloc/string.atto provide a Utf8String source candidate with append_scalar that copies the prior byte array on each append. This is not an amortized linear-time builder. LLVM currently has no stdlib/alloc/string.atto at the inspected main tree; text_fmt.atto is a different API. Do not import these as though they were one qualified common library. Next: agree bounded reserve/append/finalize and codec contracts, measure allocations, then refactor HTML escaping without changing Unicode or escaping semantics.

Execution status: NOT_EXECUTED; no compiler builds or guest receipts in this change.
