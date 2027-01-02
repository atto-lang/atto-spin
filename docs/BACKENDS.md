# Compiler backend compatibility

## Current application replays

The [native CI matrix](../.github/workflows/native-spin.yml) pins all four compilers by commit and tree. The [portable replay](../scripts/replay-native-portable.sh) runs LLVM, Cranelift and .NET. The [direct Java job](../scripts/ci-native-java.sh) uses [atto-source.java](https://github.com/atto-lang/atto-source.java) to emit classfiles, then builds and executes Native Image binaries. Both jobs run the HTTP profiles with one and four control carriers.

The separate [hosted workflow](../.github/workflows/spec-tip-graal.yml) runs Truffle on the JVM. Check out [atto-source.graal](https://github.com/atto-lang/atto-source.graal) at the commit in `GRAAL_RUNTIME_REF`, then run the following command from a clean Spin checkout with its submodules initialized.

```sh
bash scripts/replay-spec-tip-graal.sh --compiler-tests /absolute/path/to/atto-source.graal
```

The `java-classfile` job uses the same [JAVA_AOT_REF](../JAVA_AOT_REF) as the Native Image job. It invokes `HttpRootAotCli` once per guest, verifies the emitted entry point and runs those classes directly with `java`. It records the hashes separately from the native executables.

The two JVM jobs run the Rust HTTP profiles and the mixed and actor profile suites at one and four control workers. Hosted Truffle reads `ORES_CONTROL_WORKERS`. The direct classfile launcher sets `ores.runtime.control.parallelism`. Their receipts identify the execution mode as `graal` or `java-classfile`. Only the Native Image job supplies the native Java result.

The [response ownership probe](../tests/response-ownership.rs) checks the mixed handler that calls `spin.text(take! request, 200, body)`. Each compiler must accept this transfer and reject three invalid variants that borrow the request, use the obsolete call-site `mut` qualifier or reuse the request after transfer. The [signature check](../scripts/check-signatures.rs) separately rejects call operators in declarations. The HTTP profiles require executing the compiled guests.

## Legacy checker scope

The older `BACKENDS.json` and `scripts/check-backend.py` describe the original launcher and the historical `LLVM_SOURCE_REF` rejection probes. Their LLVM, Cranelift and .NET entries do not describe the native CI matrix above.

## Historical Java / Truffle checker

Use JDK 25, Maven and a C compiler. Build a clean compiler checkout at `SOURCE_REF`:

```sh
git -C ../oreslang-source.java fetch origin
git -C ../oreslang-source.java checkout --detach "$(cat SOURCE_REF)"
(cd ../oreslang-source.java && mvn -q -DskipTests package dependency:build-classpath -Dmdep.outputFile=target/classpath.txt && sh scripts/build-native-thread.sh)
export ORESLANG_SOURCE_DIR="$(cd ../oreslang-source.java && pwd)"
# Optional: export ORES_JAVA=/absolute/path/to/jdk-25/bin/java
python3 scripts/check-backend.py java
```

The check rejects a wrong revision or dirty compiler checkout. Build artifacts
are ignored by the compiler repository. Rebuild after changing the compiler
revision; source provenance alone cannot prove a previously built binary matches.
The bundled launcher is the default; compiler overrides are trusted caller input.

The native Oreslang semantic/integration suite passes at the pinned Java revision.
This is JVM execution evidence; it does not certify Graal native-image builds,
physical actor heap isolation, or LLVM runtime parity.

## Historical LLVM C++ checker

**Package execution is unsupported at this pin.** The LLVM backend does not yet
provide the import/runtime surface required by these libraries. An LLVM compiler
build succeeding is not evidence that this package can run on it.

Build the pinned compiler with LLVM 20 and CMake:

```sh
git -C ../oreslang-source.llvm checkout --detach "$(cat LLVM_SOURCE_REF)"
cmake -S ../oreslang-source.llvm -B ../oreslang-source.llvm/build   -DCMAKE_BUILD_TYPE=Release -DLLVM_DIR="$(llvm-config --cmakedir)"
cmake --build ../oreslang-source.llvm/build --target oreslang-llvmc --parallel 4
export ORESLANG_LLVM_SOURCE_DIR="$(cd ../oreslang-source.llvm && pwd)"
python3 scripts/check-backend.py llvm
```

On Homebrew, use `$(brew --prefix llvm@20)/bin/llvm-config` if LLVM 20 is not on
PATH. LLVM 23 exposed incompatible compiler APIs during local validation. The
compiler target builds on macOS; the wider native actor test target additionally
requires `threads.h`, absent from the tested macOS SDK.

The LLVM check first compiles a supported integer program as a positive control.
It then requires the listed package entry points to reject with a compiler
error and emit no IR. A broken compiler cannot satisfy the positive control.
A passing rejection check only establishes explicit unsupported behavior; it is
not a code-generation, ABI, networking, or actor-isolation test. Once imports and
runtime APIs are implemented, replace these rejection probes with executable
semantic tests before changing `execution` to `supported`.

## Historical Wasm, Cranelift and .NET entries

These are distinct Oreslang source repositories, but **Spin HTTP package
execution is unverified** on all three. Their presence in `BACKENDS.json`
is a coverage-inventory and fail-closed gate, not a portability result.

`python3 scripts/check-backend.py wasm`,
`python3 scripts/check-backend.py cranelift` and
`python3 scripts/check-backend.py net` intentionally return nonzero.
A change to any of these statuses requires actual exact-head compiled guest
HTTP/actor/ownership tests, a verified transport implementation and an
independent backend acceptance receipt. `python3 scripts/test-backend-checker.py`
exercises these denial semantics using host-only tests.

For new Java-native HTTP framing and request-smuggling regressions, see
[TRANSPORT_NEGATIVE.md](TRANSPORT_NEGATIVE.md). Tests require the real
compiler and listener and are not covered by negative manifest validation.

## Local validation (2026-10-12)

Java: `4fe60a8b7d381b69695af17f5bfead27c5469da5`.
LLVM: `76a4de42567ab7e6f3c602c683724e16d503003c`.

These are pinned snapshots, not a claim that an arbitrary future `main` works.

The backend checker validates the manifest and requires nonempty, unique, local
LLVM probes with exact expected diagnostics. Crashes, internal errors, changed
diagnostics, or accidental IR emission fail the check. Run its negative-contract
regressions with `python3 scripts/test-backend-checker.py`.

## Reusable-handler follow-up (2026-10-13)

At that revision SOURCE_REF pinned `62646c4372244723813ab06f2d122a6b2f5c0995` for the opt-in
pooled-handler runtime. The 2026-10-12 results above describe the earlier snapshot.
The pooled integration and sustained experiment are documented in REUSABLE_ACTORS.md.
LLVM package execution remains unsupported.
