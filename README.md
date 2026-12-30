# Atto Spin

Spin dispatches HTTP requests to shared and isolated actors. The mixed example serves `GET /hello` and echoes the exact UTF-8 body of `POST /echo`.

The authoritative language specification is **[atto-spec](https://github.com/atto-lang/atto-spec)** (not old Oreslang README/spec prose); portable test fixtures belong in [atto-platform-conformance](https://github.com/atto-lang/atto-platform-conformance), and portable libraries in [atto-common-source](https://github.com/atto-lang/atto-common-source). The evolving language contracts include canonical `.atto` source, `snake_case` callable names, `borrow!`/`take!`/`copy!`/`copy!!`/`share!`, [implicit borrowing](https://github.com/atto-lang/atto-spec/blob/main/language/implicit-argument-borrow-v1.md), [file/module `define const` with guarded one-time `os.read_env`](https://github.com/atto-lang/atto-spec/blob/main/language/file-module-const-v1.md), and [bitwise `<<<`/`>>>`/`ashr` versus stream `<<`/`>>`](https://github.com/atto-lang/atto-spec/blob/main/language/bitwise-and-stream-operators-v1.md). These are **target rules**, not automatic execution claims for this repo.

Treat historical `.ores` fixtures, `oreslang-*` commands, package IDs, ABIs and examples below as compatibility instructions until verified changes supersede them. No Python project tooling/tests; prefer Rust support tooling. Compiler/runtime support and parity require exact source SHA/tree, target/toolchain, executed positive and negative guest tests; host-only or zero-step CI is **not executed** evidence.

An Oreslang HTTP framework that dispatches each matched request to a shared
actor or isolated actor. Handlers use fresh actors by default; opt-in pools reuse
workers across requests. It uses `oreslang-http-routing` for route
matching and native `http` capabilities from `oreslang-source.java` for I/O.

This is a **draft HTTP/1.1 framework**. Its runtime and router dependencies are
pinned to tested compiler/router snapshots; it is not a published stable release.

## Run the mixed actor example

Use JDK 25 and Maven. Run from a clean Spin checkout. The server binds an available loopback port and prints its number.

```sh
git submodule update --init --recursive
git clone https://github.com/atto-lang/atto-source.java.git ../atto-source.java
export SPIN_JAVA_CHECKOUT="$(cd ../atto-source.java && pwd -P)"
export SPIN_JAVA_SHA="$(cat JAVA_SPEC_TIP_REF)"
git -C "$SPIN_JAVA_CHECKOUT" checkout --detach "$SPIN_JAVA_SHA"
(cd "$SPIN_JAVA_CHECKOUT" && mvn -q -DskipTests clean package dependency:build-classpath -Dmdep.outputFile=target/classpath.txt)
export ORESLANG_COMPILER="$PWD/scripts/adapters/java-candidate.sh"
bash tests/mixed-http.sh
"$ORESLANG_COMPILER" --platform=server --allow-net=127.0.0.1:0 examples/mixed.atto
```

The test starts and stops its own guest. The final command leaves the example running. In another terminal set `PORT` to the number printed by the example, run these requests and check the `X-Actor-Mode` header.

```sh
curl -i "http://127.0.0.1:$PORT/hello"
curl -i --data-binary 'hello from Atto' "http://127.0.0.1:$PORT/echo"
```

Stop the interactive example with Ctrl+C.

## Application model

See [examples/mixed.atto](examples/mixed.atto) for the current application.

The central registration/dispatch API is:

```atto
val builder = spin.builder();
val path = http_routing.path("/hello", arr[http_routing.literal("hello")]);
builder.get(path, http.handler("SharedHello")).unwrap();
val app = builder.build().unwrap();
val server = http.listen("127.0.0.1", 0, 128, 1048576, 30000);
loop {
  val request = await server.accept();
  app.dispatch(borrow! request);
}
```

Register `define actor` for shared execution or `define isoactor` for isolated
execution. The declaration determines the route's execution policy. Factories
reference immutable actor code, not application closures. The actor receives a
single-use token as `ActorMail<String>` and claims its exchange:

```atto
define isoactor Hello as
  susp receive(ActorMail<String> mail): void {
    val request = http.claim(mail.value);
    await request.respond(200, "text/plain", "hello");
    self.end();
    return;
  }
end
```

The actor owns guest access to the request/response capability. The connection
FD stays with core HTTP so keep-alive continues across requests and actor kinds.
Every operation rejects a stale sender or wrong actor. Shared routes still have
one response writer; sharing arbitrary mutable request objects is not exposed.
See [docs/OWNERSHIP.md](docs/OWNERSHIP.md) for exact guarantees.

## Routes, middleware, and extraction

`builder.route(method, path, handler, pipeline_id, contract_id, operation_id)`
accepts any method supported by the router; `get` and `post` are conveniences.
Static, parameter, and wildcard matching, strict slash handling, HEAD fallback,
OPTIONS, 404, 405, and Allow synthesis come from the router.

`builder.use(hook)` registers supervisor middleware. The canonical `.atto`
API accepts an owned implementation of `Middleware` from `src/spin.atto`.
Each `handle(mut HttpExchange request): bool` call borrows the exchange
exclusively for that invocation. Historical `.ores` callers use the
`Fnc<bool(borrow HttpExchange)>` registration API.
Hooks run in registration order after routing metadata/captures are attached,
including for framework-generated errors and OPTIONS. On an unmatched request,
`operation_id` is set **before** middleware to `spin.404`, `spin.405`,
`spin.414`, or `spin.204` (automatic OPTIONS), with pipeline/contract IDs
set to -1. Middleware must apply any global security policy independently of
route-specific metadata; no route match does not imply authorization.
Return true to continue;
return false after scheduling a response to stop dispatch. A hook returning
false without transferring the response produces an actor-owned HTTP 500 rather
than leaving the client hanging. If a hook has already transferred the response,
the framework stops dispatch even when the hook incorrectly returns true;
another hook or handler cannot reuse the revoked supervisor exchange. A hook
may inspect pipeline_id or contract_id to select auth/validation rules. Actor-local processing
belongs in that actor's receive method or synchronous helper functions, where
it cannot retain a supervisor closure. Builder operations return Result and a
second build or later registration fails.

Handlers can read `param`, `param_at`, `header`, `query`, and `cookie` values.
`spin.require_param`, `require_query`, and `require_header` return typed
`Result<String,String>` values for required nonempty inputs. Application-specific
schema validation and JSON decoding use the application's serialization library;
contract_id is preserved for selecting it. No validation is implied merely by
setting a contract ID.

`spin.text`, `html`, `json`, and `redirect` return Future<void>. The JSON helper
expects already serialized JSON. With current cross-file inference, annotate a
helper's result before awaiting it, as the example does. Native respond/start/
write/finish support UTF-8 responses; respond_bytes/read_chunk/write_bytes support
binary bodies and streaming with bounded chunks and one pending I/O operation.
The test app demonstrates CORS headers, auth, wildcard captures, binary echo,
SSE-style response streaming, and graceful shutdown.

## Verify and measure

```sh
# Freshly rebuild the exact SOURCE_REF compiler with JDK 25, then run all Spin tests.
bash scripts/ci-native.sh
# For a previously built local compiler (NOT native build-provenance certification):
./scripts/test.sh
ORESLANG_COMPILER="$PWD/scripts/compiler.sh" python3 scripts/benchmark.py
```

Tests require clean compiler/router checkouts at exact pins and execute native
Oreslang, not a compiler test double.
The launcher also rejects compiler revisions differing from `SOURCE_REF`, dirty
compiler/router trees, modified/staged/untracked Spin application sources,
any worktree or index substitution of the committed `SOURCE_REF` blob, and
router submodule pointers that differ from the committed `HEAD` gitlink
(including index-only substitutions). The
`bash scripts/test-preflight.sh` regression uses local mock repositories; it
checks preflight logic, **not** Oreslang guest execution. These checks establish
source checkout admission, not provenance of prebuilt Java class files or a
successful native CI run. Record exact run/job/step evidence separately. [docs/VALIDATION.md](docs/VALIDATION.md)
records local checks and CI activation requirements; [docs/BENCHMARK.md](docs/BENCHMARK.md) records the baseline.
[docs/PROGRESS.md](docs/PROGRESS.md) tracks the fifteen implementation steps.

The first backend is JDK HTTP/1.1. TLS termination, HTTP/2, WebSockets, multipart,
compression, JSON codecs, and signed cookies are outside this draft. Request
limits and JVM-wide parser/connection defaults are described in the runtime's
HTTP_SERVER.md; they must be configured before JDK HTTP server initialization
when embedding in another host. No automatic handler retry is performed.

## Backend compatibility

See [the compiler compatibility contract](docs/BACKENDS.md) for pinned Java/LLVM
revisions, reproducible checks, and unsupported features.

## Reusable workers and sustained load

See [reusable request actors](docs/REUSABLE_ACTORS.md) for
`http.handler("Worker").pooled(32)` and three-minute keep-alive load tests.

## Repository ownership and migration (2026-11-08)

**AttoLang** is the current public language; this code is still maintained under `ores-truffle-oreslang/oreslang-spin` in the original Oreslang organization. Preserve working `.ores` files, repo naming and package/CLI compatibility until an independently tested change migrates them.

- **Owns:** web framework/integration experiments for AttoLang and guest execution contracts.
- **Not this repository:** production multi-tenant cloud management.
- **Code ownership:** [atto-lang](https://github.com/atto-lang) is the destination for language semantics, core/std, compilers, developer tools, libraries and demos. [atto-co](https://github.com/atto-co) independently owns managed infrastructure, tenancy, identity, billing and production deployments. A separate `atto-*` repo is not by itself a verified Git transfer or equivalent source tree.
- **Proposed migration, not authorization:** existing repository into `atto-lang/oreslang-spin` with original name, history and numeric GitHub ID; no first-wave direct move into `atto-co`. A later production product spinout requires its own approval.

**Repository transfer playbook:** coordinate in [issue #26](https://github.com/ores-truffle-oreslang/.github/issues/26) and review [private migration draft #25](https://github.com/ores-truffle-oreslang/.github/pull/25). Capture stable numeric ID, exact head SHA/tree, PRs, releases, packages, GitHub Pages, dependencies, branch/ruleset protections, Actions runners, secrets, App/webhook grants and rollback plan. Require explicit source and target administrators plus independent security reviewer. Never export/mirror private sources as a shortcut. After an actual GitHub ownership transfer, verify unchanged ID/history/tree, re-bind security controls and run exact-head CI. A job with `steps=[]` or `steps=null` is `NOT_EXECUTED`, and host/reference results do not prove compiled AttoLang guest or production HTTP execution.

## Typed HTML rendering (experimental)

The native `spin_html.Html` class escapes untrusted text using fixed-tag
factories, and `spin.render_html` responds through the existing actor-owned
`HttpExchange` capability with `nosniff`. Canonical fixtures use `.atto`;
legacy `.ores` remains for compatibility. This is buffered HTML, not a
streaming renderer or arbitrary attribute sanitizer. See
[typed HTML rendering](docs/HTML_RENDER.md).

## Strict HTTP framing candidate

See [framing replay history](docs/HTTP_FRAMING_JAVA2629_CANDIDATE.md). The expanded wire oracle requires 25 raw-wire checks and an exact functional receipt. Historical compiler results in those notes are not current acceptance; the current candidate must execute on its committed Java pin.

## Sustained pooled-actor benchmark (review candidate)

[PR #9](https://github.com/ores-truffle-oreslang/oreslang-spin/pull/9) provides a separate, opt-in native Java guest benchmark and Linux process resource sampler. It uses the canonical tracked `tests/sustained-pool-server.atto` fixture, exact Git checkout/pin guards and 180-second configurable sustained HTTP requests. Run `python3 scripts/test-sustained-matrix.py` and `python3 scripts/sustained-matrix.py --duration 180 --concurrency 100,1000,10000 --out /tmp/spin-pooled-sustained` from an admitted clean checkout. Host-only harness tests are not guest benchmark results; record real CI runner, SHA/tree, resource limits and nonzero steps. See [benchmark contract](docs/SUSTAINED_POOLED_BENCHMARK.md).

For a cross-backend trial, use the same committed fixture and identical concurrency, warmup, duration, pool size and admission limits for each qualified compiler. Pass its clean checkout, full revision, and reviewed portable server adapter:

```sh
python3 -B scripts/sustained-matrix.py --backend llvm /absolute/compiler FULL_COMMIT_SHA /absolute/server-adapter \
  --duration 180 --warmup 10 --concurrency 100,1000,10000 --out /tmp/spin-llvm-sustained
```

The adapter must execute the actual compiled guest in its own process (use `exec` for a shell launcher). The report records compiler and Spin commit/tree hashes, adapter digest, launch-to-ready time, throughput, latency percentiles, RSS, and process thread counts on Linux or macOS. Host and guest AOT provenance and scheduler carrier counts require their own receipts. Compare results only with matching test configuration and comparable host load.

### Current AttoLang source migration (candidate)

Use a plain parameter for read-only access, `mut` for access that can modify the referenced value, and `rebind` only for reassignment of the parameter itself. Keep `borrow!`, `take!`, `share!`, and `copy!` at call sites or in expressions.

For example, `Html.h1(child)` reads the child. In `app.dispatch(borrow! request)`, the `mut HttpExchange` parameter makes the loan exclusive for the synchronous call. The dispatcher forwards the loan to middleware. Once a handler takes over the response, the caller must not reuse the exchange. A borrowed exchange cannot cross a suspension.

The rendering example (`examples/render.atto`) prints its loopback port at startup and serves the same escaped page at `/page?name=Alice` through an isolated actor and `/page/shared?name=Alice` through a shared-scheduled actor. Both use `susp receive`, claim their own exchange, and create a fresh page through the same imported renderer. Responses report the actor mode in `X-Actor-Mode`. The pinned Java compiler uses `define isoactor` for its executable isolated actor API.
