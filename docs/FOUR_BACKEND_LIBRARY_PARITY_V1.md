# Spin server: four-backend qualification and library migration v1

Status: draft target, no new executed guest receipt. Existing BACKENDS.json stays authoritative for historical pinned support and rejection boundaries. Do not interpret a successful compiler build, host test, native transport demo or compile-only check as Spin server execution.

## One application, four implementations

Use the unchanged canonical .atto application, router gitlink and tests across all four compilers. No backend-specific forks of the Spin application. Backend adapters may translate CLI invocation and compile/link/run mechanics, but must not replace guest behavior with host code.

| Backend | Canonical source repository | Historical status | Next gate |
| --- | --- | --- | --- |
| Java | atto-lang/atto-source.java | supported at legacy pin; current canonical head not qualified | clean JDK 25 rebuild, replay all entrypoints and HTTP suite |
| LLVM | atto-lang/atto-source.llvm | unsupported at legacy pin | resolve imports, actor declarations, HTTP capability and runtime linking; run native executable |
| Cranelift | atto-lang/atto-source.cranelift | unverified | compiled guest imports, collections, actors, async HTTP and executable linkage |
| .NET | atto-lang/atto-source.net | unverified | compiled guest semantics, actor runtime and HTTP; qualify NativeAOT separately |

The current 12 tracked .atto paths consist of two imported library modules and ten program/fixture entrypoints. All programs must check; builder and HTML golden fixtures must execute; the real HTTP server suite must execute. The router suite must also execute. Load and profiling fixtures require separate sustained runs. A module inventory is not proof of every export being compiled.

## Candidate replay

Run from a clean Spin checkout with committed submodules initialized, a clean compiler checkout, a freshly built compiler and a reviewed adapter accepting the existing --check / --platform=server / --allow-net CLI protocol:

```sh
bash scripts/check-portable-server.sh java "$SPIN_SHA" "$JAVA_CHECKOUT" "$JAVA_SHA" "$JAVA_ADAPTER"
bash scripts/check-portable-server.sh llvm "$SPIN_SHA" "$LLVM_CHECKOUT" "$LLVM_SHA" "$LLVM_ADAPTER"
bash scripts/check-portable-server.sh cranelift "$SPIN_SHA" "$CLIF_CHECKOUT" "$CLIF_SHA" "$CLIF_ADAPTER"
bash scripts/check-portable-server.sh net "$SPIN_SHA" "$NET_CHECKOUT" "$NET_SHA" "$NET_ADAPTER"
```

Use absolute executable adapter paths; GNU timeout/gtimeout is required. The script checks clean exact commits before and after, including submodules, records adapter Git blob identity, checks each program, runs builder and HTML, and reuses the router and existing HTTP integration suite. It does not build the compiler, implement backend adapters, attest their behavior, or certify executable provenance. No adapter for an unsupported backend is provided yet. Keep the existing historical backend checker and its negative controls unchanged.

For real qualification record the exact Spin commit/tree, compiler commit/tree, submodule commits, canonical library source versions, target, runtime/toolchain, adapter source and build provenance, executable digest, check/execute logs, actual test assertions, and process exit. Require completed material CI steps or independently verified equivalent execution. Distinguish NOT_EXECUTED, UNSUPPORTED, FAILED and PASS. Promote BACKENDS.json only with corresponding checker changes and evidence.

## Library ownership and current audit

All four canonical compiler repositories expose stdlib/core, stdlib/alloc and stdlib/std directories. atto-common-source maintains shared source contracts and reference fixtures; production implementations remain backend-owned. See its docs/FREESTANDING_LIBRARY_LAYERS.md. Existence of a source directory does not establish a usable API.

| Spin call site | Present dependency | Intended boundary |
| --- | --- | --- |
| src/spin.atto dispatch | fresh Array<String> of path segments per request | core borrowed segment view; alloc bounded owned buffer only when necessary |
| src/spin.atto Builder/Application | Array<Binding>, Array<Fnc<...>>, copied paths | alloc explicit capacity, freeze route table after build; core indices/results |
| src/spin.atto Allow synthesis | repeated String concatenation | alloc bounded buffer and checked lengths |
| src/render/html.atto | replace_literal chain and repeated fragment concatenation | core byte/Unicode classification; alloc bounded builder with one escaping pass after semantic equivalence |
| examples and server fixtures | http, stdio, Future, ActorMail | std hosted networking/IO/actor interfaces, no backend host types exposed |
| router dependency | relative submodule imports | canonical portable package identity and pinned source provenance |

Never move hosted networking or scheduler calls into core. Core is allocation-free and OS-independent; alloc depends on core and an explicit allocator, not std; std hosts HTTP, task, time, channels and platform capabilities. Verify public API names from each backend and normative atto-spec before rewriting source. Do not invent common import spellings or substitute unverified reference modules for production implementations.

## Staged implementation and tests

1. Qualify canonical Java compiler and router, including the existing framing candidate #6; retain old pins until replacement evidence exists.
2. Establish core borrowed slices, Result/Option, checked arithmetic and string/byte classification across four compilers.
3. Establish alloc owned bytes, bounded growable buffers, explicit capacity/exhaustion and deterministic cleanup. Measure current baseline before replacing allocation sites.
4. Refactor HTML first against its existing golden tests and add exact Unicode/output length/capacity controls. No raw HTML escape hatch.
5. Refactor path extraction and response metadata with bounded buffers and immutable route tables. Preserve request ownership and nonreentrant actor turns.
6. Implement canonical std HTTP capability, actor and Future behavior in LLVM, Cranelift and .NET as missing features are identified by actual compiler diagnostics. Do not replace the server with host-side HTTP implementations.
7. Execute the same HTTP suite across all four, then qualify AOT, single-worker and multi-worker modes independently.
8. Add allocator accounting: live/peak bytes per actor and request, capacity exhaustion, reclamation after response/cancellation, and no steady-state allocation claims without measurements. Java JVM support is not proof of zero GC; .NET NativeAOT alone is not proof either.
9. Prove route table bounds, checked size arithmetic, single response ownership and release-on-error/cancellation in bounded models, then bind proofs to actual compiler/runtime invariants and executable guest tests.
10. Publish cross-backend conformance fixtures and exact evidence in atto-platform-conformance, normative changes in atto-spec, and shared source contracts in atto-common-source.

## Existing work and non-overlap

Spin draft #5 owns sustained keep-alive and pool benchmarking (including source changes); #6 owns Java exact-head framing replay and changes the integration harness. This draft adds a separate replay entrypoint and migration contract; it does not modify either draft's existing files or replace their assertions. Reconcile the current integration harness and sustained-load changes before final qualification; perform the organization-wide semantic overlap audit before merge.

No guest source changes or support promotions are included in this first stage.

## December 10 candidate replay

Spin source `81a1d54cc936a7c0c5da68e344b7d66486ce6ffb`, tree
`23c014f9d03ecd8143ee168665eadec212831257`, was replayed on macOS arm64.
The router gitlink is `db1e7b9fb63d5362aaf543806e170f46cdf20055`.
The consulted specification is `97b4bdcd1f5f2f8b3cde5d3cc862b67fb7071adf`.

| Backend | Compiler candidate | Executed result | Remaining Spin work |
| --- | --- | --- | --- |
| Java | `c3d8b32019bbd11fd454057ebd0f3938b8b4a943` | JDK 25.0.4.1. Builder and HTML guests, router golden, and 127 HTTP integration checks passed. The resumed-condition catch fix passed 45 Java tests. | Seven of ten entrypoints check. The two profiling servers require `http_queued_ns`. The sustained pool server requires `pooled_created` and the legacy server-wide counter API. |
| LLVM | `c62dcf2271317a21a40c0be599c3f4c0c46fbd8f` | LLVM 20.1.8. Compiled native HTTP actors passed release and sanitizer tests. The scheduler, VM bootstrap, frame failure and exchange ownership tests also passed, nine CTests in total. | Rust and C++ compiler entrypoints reject the Spin package. The Rust path lacks general package imports. The C++ path lacks the typed receive and scoped interface surface required by Spin. |
| .NET | `fd834b418769c08c8290f129ca942c5ccc7713e0` | .NET SDK 10.0.404. The closed HTTP-handler compiler produced a NativeAOT executable that served 32 responses, resumed all 32 actors and reclaimed live exchanges and actor allocations. | General module mode rejects ownership bangs and collection operations used by Spin. The HTTP-handler emitter still relies on a host-owned router and listener. |
| Cranelift | `01898eed61e147c5f1ca4374b1f2942954991d03` | Rust 1.99.1. Linked scalar guests with nested comment trivia executed through real native calls. The import, HTTP admission and completion suites passed 49 tests, with two receipt-dependent tests ignored. | Spin still requires named module, class and actor lowering. The CLI rejects Spin at the module profile gate. |

The Java replay exits nonzero because it requires all ten entrypoint checks.
The three native backends each passed a compiled scalar control and rejected
the ten Spin entrypoints. The backend capability manifest continues to describe
its historical pins.

The follow-up replay tested Spin `657eabbd34958357dfb15ca0acabd84ca6d0f212`
(tree `7a8f6235c88a0103201f641f1efac9794b571a5f`), Java
`ffe3557ace4bc7f22a5c216148862e44d4df647c` (tree
`9e73de4d25fcbbbdb30b1db6afb1829bb33e6c8f`) and OTel
`0620995af5a0afe0a6e3a607dfe4806c79bb5b53`. Java again passed all 127
HTTP integration checks and now checks eight of ten entrypoints. The pooled
profiling guest served both actor kinds, emitted accept timing metrics and
shut down with zero active exchanges. The concurrent profiling fixture
still requires `HttpServer.serve`, and the sustained pool fixture still
requires the old server-level pool counters. The native backend probes
still reject all ten Spin entrypoints.

The sustained-pool follow-up tested Spin
`25e705e593cc90a3d17aa889b710eb87ee5c3a90` (tree
`4e4a06fb9dbe0cc67764bc3435a7fcd396af5388`) and Java
`1d704dcc15ebcf78fe1aece7b92b904e45c517fc` (tree
`de7690748dcb0d9332c5524c587d0e4ffad28ff3`). Java checks nine entrypoints and
still passes 127 HTTP integration checks. The sustained guest exercised fresh
and pooled shared and isolated actors, verified its scheduler work header on
104 dispatches, and reported 101 pooled workers created, one reuse and zero
active exchanges after shutdown. This was a loopback functional run.
`tests/profiled-concurrent-server.atto` remains blocked on `HttpServer.serve`.

## Hosted replay and native compiler follow-up

At Spin `c12b335608b5de35ee6a93d32b2cff28f458eeb3` (tree
`a30b087bd684af337af2c6a5aaec86fe43af9d12`), the Linux Java hosted
replay passed the router golden and all 127 HTTP integration checks.
The replay failed the full entrypoint gate because the concurrent profiling
guest calls the unavailable `HttpServer.serve`. The pin preflight passed.
[Java replay](https://github.com/atto-lang/atto-spin/actions/runs/48588061039)
[Pin preflight](https://github.com/atto-lang/atto-spin/actions/runs/48588061113)

- LLVM candidate `04c978d2645094602e697abe1e54049f8f523dd6` (tree
  `54e95f85248a6005b788884409f47c11e7371204`) compiled a private
  `receive(ActorMail<int>)` to native machine code. The native scheduler
  dispatched the handler through a checked actor frame, and the HTTP
  example returned the guest-written status over TCP. Eight targeted
  CTests passed, including the release and sanitizer TCP suites. The
  Spin scalar control passed. All ten Spin entrypoints still fail the
  LLVM C++ frontend, including the guests that need string mail.
  [LLVM compiler draft](https://github.com/atto-lang/atto-source.llvm/pull/2046)
- Cranelift candidate `8ae8b36bf16a23a07280389b0d105d3d8d816d5e` (tree
  `f70fb81109a2a18fa6458a2530b0f7b97457fdd9`) executed a guest that
  returned 42 through separately compiled public modules and private
  helpers. Four targeted suites passed 41 tests, with one receipt-dependent
  test ignored. The broad suite stopped at three macOS failures that also
  reproduced on the parent compiler. The Spin scalar control passed. All
  ten Spin entrypoints still fail at package or import admission.
  [Cranelift compiler draft](https://github.com/atto-lang/atto-source.cranelift/pull/865)

## Production HTML escaping on .NET NativeAOT and Java

The HTML constructor now calls `src/render/html_text.atto`. The
`verification/html_text.atto` guest imports that same production source and
checks literal replacement, concatenation, Unicode, NUL replacement, empty
input and entity escaping.

- .NET SDK 10.0.404 on macOS arm64 built both the compiler and guest as
  NativeAOT executables. The guest returned 42. The compiler was
  `61e75df3ca6841dfbabe6aea3d6ffb3003ea5100`, tree
  `c71f3fe5b12189998e17e1d639bbebbec45b6d00`. Spin was
  `4e06cf4246c1042a2d897eca11d28b462622c4dd`, tree
  `158b15634ee09ad5f0eb01602364299f11de5ddd`. The exact two-source graph
  SHA-256 was `c70ff3cfec51b4b2b5a370069e9e766f500a34a5785a137ce794fca2b08a499e`.
  The generated CIL SHA-256 was `354add2df09330684952587a0e5eff02913675449f6d80203637005e1c30223e`.
  The executed guest SHA-256 was `a5201eeff1e7ae951b048db0d025b0e9252a38e999bb30bc858c6420baeb9911`.
  All 129 .NET verification suites passed. The compile inventory admitted
  the text guest and rejected ten other entrypoints. Borrowing, collections
  and the complete HTTP application remain open.
  [.NET compiler draft](https://github.com/atto-lang/atto-source.net/pull/983)
- Java candidate `1d704dcc15ebcf78fe1aece7b92b904e45c517fc` executed the text
  guest and full HTML golden at Spin `15fc041dece4e3067c4168c1a05f767a643dcc08`,
  tree `23c66cbc8b3e8e4cf08b20d60a3b851417461bc1`. The router golden and
  all 127 HTTP integration checks passed. Ten of eleven entrypoints check.
  The concurrent profiling fixture still requires `HttpServer.serve`.
- Cranelift still stops at the Spin package marker and rejects all eleven
  entrypoints in the expanded inventory.

## Production HTML escaping on LLVM AOT

The LLVM compiler at `2395862eace928d034d28efe221c318d605bb8f0`
(tree `9e33a0e7ebf242fc402ecd74586523d5d5bdb552`) compiled and executed
the same production text guest from Spin
`d466676caed3250fb9c424c8632872c29ebb5fd5` (tree
`92bcf5ecf813f2a4f205d181191886188cae08a7`). The macOS arm64 executable
returned 42 at O0, O2 and under ASan/UBSan. The emitted IR used an internal
module helper and six native literal-replacement calls. Its SHA-256 was
`a1df0573117f540be89d59ab673b9d37dfb3609b6d30e8b740fa388e3773a196`.
The executed O2 binary SHA-256 was
`fd17b981607122852d82ca94abd45e50d3a379909fd95de3c9d7f835d24a4710`.

Eight focused CTests passed for native strings, module visibility and the
checked HTTP actor integration. The broader suites encountered a fixture
that declares the reserved `Box` type and a variadic stdout fixture that
expects mixed String and int arguments to be rejected. Both outcomes
reproduced on the parent compiler. The compile inventory now checks one of
eleven entrypoints on LLVM. The full application still needs String exchange
mail, scoped interfaces and additional collection and runtime lowering.
[LLVM compiler draft](https://github.com/atto-lang/atto-source.llvm/pull/2046)

## Canonical package and shared HTML text guest on all four backends

Spin `aa9c906558623f11500310a5f2ee8087859ae2dd` (tree
`3e121ec854f5bc74deca527960f5b221ce8f529d`) uses `.atto.pkg.toml`
with explicit source roots. Its verification guest uses the imperative
`if … do` form. All four compilers executed that same guest and reached the
expected result of 42 on macOS arm64. The production escaping source is
unchanged from the earlier runs.

| Backend | Executed evidence |
| --- | --- |
| Java | Guest exit 42, full HTML golden, router golden and 127 HTTP integration checks passed. Ten of eleven compile. The concurrent profiling fixture still requires `HttpServer.serve`. |
| LLVM | The normal AOT driver linked the guest executable. Exit 42. Executable SHA-256 `fd17b981607122852d82ca94abd45e50d3a379909fd95de3c9d7f835d24a4710`. |
| .NET | The NativeAOT compiler produced a linked source graph with SHA-256 `eaeff3e0145f75eabeaa7171aabe85624e2dd035cd694d751a4ba6eea8f9fdca`. The statically linked guest printed 42. |
| Cranelift | Native linked JIT output 42. Compiler `e214dec8aa66e4c3ce4f8e734c1431be6e5a790b`, tree `60de7d0efc77ad52e9c4d54cd3d5ebb935f1a020`. Emitted CLIF SHA-256 `38344d2800eb65353db59e7128aa8a74a0633368dbadd8808277ee7670696722`. Fifty focused tests passed and one receipt-dependent test was ignored. The broad suite still hits its three prior macOS JIT flag and ELF expectations. |

The same Cranelift revision also checked, lowered and ran the guest in an
offline Linux arm64 container with Rust 1.99.1. The AArch64 ELF compiler
SHA-256 was `7575dfac1753e3947cff6331288c68c7f22e7d568b1ddeb81e387a005d0102c8`.
The emitted CLIF SHA-256 was
`209329d1207dbdc110f966681432208d8799e6fe0f23dc23d6286ea88de195a1`, and
the native JIT printed 42.

Cranelift checks the shared text guest. Its other ten entrypoints still
require dependency package authority or source features outside the linked
profile, including classes, tagged sums and actors. Full Spin execution
across all four backends remains open.
[Cranelift compiler draft](https://github.com/atto-lang/atto-source.cranelift/pull/865)

## Java execution of the complete Spin entrypoint inventory

Spin `71f857722560031ee18a184b263a911276d5dba3` (tree
`f9187ed2e9a852f48c2e282d05740b50f74aaed3`) transfers the exchange into
`Application.dispatch` with `take!`. Middleware still receives a scoped
exclusive loan for each hook. The concurrent fixture declares a readonly
dispatcher receiver and gives each supervisor lane ownership of one exchange.
The candidate replay now runs that fixture over loopback.

Java `59ae3089fa4b349c35e56d83994dfdf1a64aacf5` (tree
`a4d73d22d6c72afa333efbf0c79c90bde52eb8a2`) passed 35 focused HTTP runtime
tests. A clean JDK 25 build on macOS arm64 checked 11 entrypoints and three
imported modules. The HTML golden, HTML text guest, router golden and 127
HTTP integration checks passed. The four-lane fixture served 16 shared and
16 isolated actor requests and emitted 32 routing samples. It completed all
33 exchanges including shutdown, with zero rejections, zero active exchanges
after shutdown and a peak of 12 active exchanges.

The same Java class build ran the six other entrypoints under GraalVM 25 on
Linux arm64 in an offline container. Both HTTP examples returned the expected
bodies, including escaped HTML. The load, pooled, profiled pooled and
sustained pool fixtures served their configured actor modes and shut down.
All eleven entrypoints have execution evidence across these two runs.
[Java compiler candidate](https://github.com/atto-lang/atto-source.java/commit/59ae3089fa4b349c35e56d83994dfdf1a64aacf5)

## LLVM String actor mail over native HTTP

LLVM `9aaca1be35373ff23d8c418c4e1c67856c689e91` (tree
`ed60d1f903e1b2e1c75b65e65739c79846feed93`) runs a compiled
`receive(ActorMail<String>)` through the authenticated DATA frame. Its
native HTTP fixture hands the validated method and target to the guest.
An imported Atto helper selects the route and the guest writes the response
status. Strings are copied into a turn-local region and retired before
response publication. Tests reject using the scalar send ABI for String
mail and storing a String handle in an integer actor field.

On macOS arm64, LLVM 20.1.8 and Apple Clang built the release and
ASan/UBSan executables. Each served 2,005 admitted requests across
128 actors, rejected eight invalid frames at transport admission and
reported zero transport errors. Ten focused CTests passed. The release
executable SHA-256 was
`e875f795e40b59a9619ca683df3e1006cc0e00027e8d4edbe287763a443302c5`.
The ordinary AOT driver again ran Spin's unchanged HTML text guest and
returned 42.

The full Spin check still passes one of eleven entrypoints on LLVM. The
mixed server now reaches its `val request = http.claim(mail.value)` binding.
Spin's typed exchange claim, request operations, router and actor suspension
remain open on LLVM.
[LLVM compiler draft](https://github.com/atto-lang/atto-source.llvm/pull/2046)

## Java replay of implicit borrowing and both actor modes

Spin `73acec824f517142b9ecb9aa5f7fa62a581f539c` (tree
`dd870be9492fe62324345b45669f83acdb339202`) was tested with Java
`c6b7098567bfe3cf25b6bfd10e0a7bbfb360c25f` (tree
`2176617f36bfa869662a479f53a24132bcc53395`). The Java candidate includes
the merged implicit call-loan reservation fix. The source pins spec
`7045b5e36e302d7fbdf1c4c95d15616c0a2fa532`.
[Java loan fix](https://github.com/atto-lang/atto-source.java/pull/3591)

Forty-six focused Java borrow, actor isolation and HTTP tests passed.
The replay checked 16 entrypoints and four imported modules. It executed all
four linked allocation, escape and text-width fixtures, the router and HTML
goldens and 144 HTTP checks, including 25 raw-wire checks. The concurrent
profile completed 33 exchanges with zero still active. The rendering demo
returned 16 shared and 16 isolated responses whose escaped bodies and
headers matched exactly.

Readonly call sites use plain arguments where the compiler checked owner
reuse. Mutable calls use `mut` and dispatch keeps its `take!` handoff. The
candidate keeps explicit parameter contracts and two router decision borrows
where inference reported a move. Java accepts `susp receive` and its
executable `isoactor` spelling. The stronger `define isolated actor`
declaration still requires compiler-owned arena and sealed-state lowering.
[Spin migration](https://github.com/atto-lang/atto-spin/pull/21)

### Canonical isolated actor spelling

Current Spin source uses `define isolated actor`. The historical Java execution above was measured on its earlier source revision. The corrected source requires fresh backend qualification.
