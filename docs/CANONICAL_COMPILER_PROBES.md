# Canonical compiler entrypoint probes

These are diagnostic commands, not backend acceptance. The CLI shapes were checked against the canonical compiler source: Graal OresMain.java, LLVM src/main.rs and ci/test_native_aot.sh, Cranelift src/main.rs, and .NET compiler/Ores.Net.Compiler/Program.cs.

- Graal: build the reviewed clean checkout with JDK 25 and Maven (clean package plus org.apache.maven.plugins:maven-dependency-plugin:3.7.0:build-classpath with target/classpath.txt). Export SPIN_JAVA_CHECKOUT and SPIN_JAVA_SHA. The executable scripts/adapters/graal-guest.sh passes through the existing server and network flags unchanged. Its caller is responsible for fresh build and dependency provenance. The legacy SOURCE_REF is unchanged.
- LLVM: use `llvm` for the Rust-hosted `atto-llvm` executable. The probe emits LLVM IR to a temporary directory and requires a nonempty output. Use `llvm-cpp` for the CMake-built `oreslang-llvmc` executable and its `--check` path.
- Cranelift: build the documented orescranelift / attoc-cranelift executable. Probe uses the check subcommand.
- .NET: use an executable launcher for Ores.Net.Compiler. The Spin probe runs `check-modules` with the Spin checkout as the source root.

Run `bash scripts/probe-compiler-entrypoints.sh BACKEND /absolute/compiler-launcher`. It requires a scalar compiler check to pass before probing all tracked Spin examples and tests. It collects every entrypoint failure and exits nonzero if any check fails. Use the candidate replay runner for Graal guest execution, with `SPIN_JAVA_CHECKOUT` and `SPIN_JAVA_SHA` matching its compiler checkout.

Do not adapt LLVM, Cranelift or .NET by discarding --allow-net or --platform=server. Their real runtime adapters need an equivalent enforced capability interface and executable HTTP/actor semantics first.

## Alloc audit

Java, Cranelift and .NET stdlib/alloc/string.atto provide a Utf8String source candidate with append_scalar that copies the prior byte array on each append. This is not an amortized linear-time builder. LLVM currently has no stdlib/alloc/string.atto at the inspected main tree; text_fmt.atto is a different API. Do not import these as though they were one qualified common library. Next: agree bounded reserve/append/finalize and codec contracts, measure allocations, then refactor HTML escaping without changing Unicode or escaping semantics.

Execution status: NOT_EXECUTED; no compiler builds or guest receipts in this change.
