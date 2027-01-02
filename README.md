# Atto Spin

Spin dispatches HTTP requests to shared and isolated actors. The mixed example serves `GET /hello` and echoes the exact UTF-8 body of `POST /echo`.

The authoritative language specification is **[atto-spec](https://github.com/atto-lang/atto-spec)** (not old AttoLang README/spec prose); portable test fixtures belong in [atto-platform-conformance](https://github.com/atto-lang/atto-platform-conformance), and portable libraries in [atto-common-source](https://github.com/atto-lang/atto-common-source). The evolving language contracts include canonical `.atto` source, `snake_case` callable names, `borrow!`/`take!`/`copy!`/`copy!!`/`share!`, [implicit borrowing](https://github.com/atto-lang/atto-spec/blob/main/language/implicit-argument-borrow-v1.md), [file/module `define const` with guarded one-time `os.read_env`](https://github.com/atto-lang/atto-spec/blob/main/language/file-module-const-v1.md), and [bitwise `<<<`/`>>>`/`ashr` versus stream `<<`/`>>`](https://github.com/atto-lang/atto-spec/blob/main/language/bitwise-and-stream-operators-v1.md). These are **target rules**, not automatic execution claims for this repo.

Treat historical `.ores` fixtures, `oreslang-*` commands, package IDs, ABIs and examples below as compatibility instructions until verified changes supersede them. No Python project tooling/tests; prefer Rust support tooling. Compiler/runtime support and parity require exact source SHA/tree, target/toolchain, executed positive and negative guest tests; host-only or zero-step CI is **not executed** evidence.

Handlers use fresh actors by default. Opt-in pools reuse workers across
requests. The application links the declared `@atto-lang.http.routing`
package for route matching and uses Atto's hosted `http` capabilities for I/O.


This is a **draft HTTP/1.1 framework**. Its runtime and router dependencies are
pinned to compiler, router, and telemetry snapshots; it is not a published stable release.

## Run the mixed actor example

Check [native application CI](.github/workflows/native-spin.yml) for the native executables of all four backends. The commands below run [atto-source.graal](https://github.com/atto-lang/atto-source.graal) through Truffle. The guest replay and pooled benchmark use `GRAAL_RUNTIME_REF`. Hot deployment uses `GRAAL_HOT_DEPLOY_REF`.

The [direct Java build](scripts/ci-native-java.sh) independently pins [atto-source.java](https://github.com/atto-lang/atto-source.java) in `JAVA_AOT_REF`. It lowers each HTTP program to JVM classes and builds an application executable. A successful Truffle replay supplies no evidence for this compilation path.

Use a matching GraalVM JDK 25, Maven and a C compiler from a clean Spin checkout. The C compiler builds the library that holds actor state; without it an actor cannot start. The server binds an available loopback port and prints its number.

```sh
git submodule update --init --recursive
git clone https://github.com/atto-lang/atto-source.graal.git ../atto-source.graal
export SPIN_JAVA_CHECKOUT="$(cd ../atto-source.graal && pwd -P)"
export SPIN_JAVA_SHA="$(cat GRAAL_RUNTIME_REF)"
git -C "$SPIN_JAVA_CHECKOUT" checkout --detach "$SPIN_JAVA_SHA"
(cd "$SPIN_JAVA_CHECKOUT" && mvn -q -DskipTests clean package org.apache.maven.plugins:maven-dependency-plugin:3.7.0:build-classpath -Dmdep.outputFile=target/classpath.txt && sh scripts/build-native-thread.sh)
export ORESLANG_COMPILER="$PWD/scripts/adapters/graal-guest.sh"
bash tests/mixed-http.sh
"$ORESLANG_COMPILER" --platform=server --allow-net=127.0.0.1:0 examples/mixed.atto
```

The test starts and stops its own guest. The final command leaves the example running. In another terminal set `PORT` to the number printed by the example, run these requests and check the `X-Actor-Mode` header.

```sh
curl -i "http://127.0.0.1:$PORT/hello"
curl -i --data-binary 'hello from Atto' "http://127.0.0.1:$PORT/echo"
```

Stop the interactive example with Ctrl+C.

## Actor profiles

| Example | Profile | Route and behavior |
| --- | --- | --- |
| [mixed.atto](examples/mixed.atto) | Shared | `GET /hello`, fresh actor per request on the shared scheduler |
| [mixed.atto](examples/mixed.atto) | Isolated | `POST /echo`, exact body echo in an isolated execution domain |
| [serial_concurrent.atto](examples/serial_concurrent.atto) | Serial | `POST /serial`, one live receive across suspension |
| [serial_concurrent.atto](examples/serial_concurrent.atto) | Concurrent | `POST /concurrent`, overlapping live receives in one ordinary actor |
| [unary_http.atto](examples/unary_http.atto) | Unary HTTP | `POST /unary`, returns a typed owned `HttpResponse` |
| [pooled_http.atto](examples/pooled_http.atto) | Pooled | `POST /pooled`, reuse up to four workers with independent guarded state |

The last three example files target the current actor, timer, state, and unary
reply contracts in [atto-spec](https://github.com/atto-lang/atto-spec). LLVM, Cranelift and .NET exercised all six profiles on Spin `6906d26`.
The [native workflow](.github/workflows/native-spin.yml) reruns them for each change.
The [Graal guest workflow](.github/workflows/spec-tip-graal.yml) exercises the same sources on the JVM.
All request-specific data stays local to each
receive. The serial and concurrent routes use one worker each, with monotonically
increasing per-actor response sequence numbers and a guarded in-flight receive
counter. A concurrent peak greater than one establishes simultaneous logical
invocations even on one physical carrier.

With an admitted server compiler adapter:

```sh
bash tests/mixed-http.sh
bash tests/actor-profiles-http.sh
```

The unary actor declaration is also preserved byte for byte in
`verification/http_unary_actor.atto` for native hosted-receive ABI replay.
`verification/http_text_actor.atto` is a historical direct-field compatibility
fixture used for native runtime and performance receipts. The application and
pooled actor tests use sealed state guards.

The second test checks UTF-8 body echo, one-live-receive serial behavior,
same-incarnation reentrancy, typed unary response, four-worker bounded reuse and
graceful server shutdown. It must pass on actual compiled application sources
before these profiles earn backend verification.

## Package use

Declare the local Spin checkout as a dependency in the consuming application's
`.atto.pkg.toml`.

```toml
[dependencies]
"@atto-lang.web.spin" = { path = "dependencies/spin" }
```

Import the public application and HTML namespaces through their declared exports.

```atto
import module spin from pkg "@atto-lang.web.spin/spin";
import module spin_html from pkg "@atto-lang.web.spin/html";
```

The router and telemetry packages resolve through Spin's own declared path
dependencies. Middleware implementations name `spin.Middleware`. The portable
suite executes a separate package consumer with these imports and the actual
HTML factory and builder API.

## Application model

See [examples/mixed.atto](examples/mixed.atto) for the current application.

The central registration/dispatch API is:

```atto
val builder = spin.builder();
val path = http_routing.path("/hello", Array.of(http_routing.literal("hello")));
builder.get(path, http.handler("SharedHello")).unwrap();
val app = builder.build().unwrap();
val server = http.listen("127.0.0.1", 0, 128, 1048576, 30000);
loop {
  val request = await server.accept();
  app.dispatch(take! request);
}
```

Register `define actor` for shared execution or `define isolated actor` for isolated
execution. The declaration determines the route's execution policy. Factories
reference immutable actor code, not application closures. The actor receives a
single-use token as `ActorMail<String>` and claims its exchange:

```atto
define isolated actor Hello as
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

## Passing arguments and receivers

Functions and methods borrow their arguments by default. Write the plain value
and omit `borrow!`:

```atto
val title = spin_html.Html.title(text);  // borrows text
val again = spin_html.Html.title(text);  // text is still usable
```

`Html.title(borrow! text)` means the same thing, so the marker adds nothing
there. Write an ownership marker only when the call needs something other than
the default read-only borrow:

| Call | When to use it |
| --- | --- |
| `f(value)` | The default: `f` reads `value` and the caller keeps it |
| `f(borrow! value)` | `f` declares the parameter `mut`, so it needs exclusive access for the call |
| `f(take! value)` | `f` declares the parameter `mut` or `rebind` and becomes the owner |
| `f(share! value)` | Pass a shared handle |
| `f(copy! value)` | Pass a copy, where the type permits it |

The compiler rejects a plain argument for a `mut` parameter, so
`hook.handle(borrow! exchange)` keeps its marker: `handle` declares
`mut HttpExchange`.

Signatures never contain `borrow!`, `take!`, `share!` or `copy!`; those belong to
the call. When a function keeps a `mut` or `rebind` parameter, for example by
storing or answering it, the call has to use `take!`:

```atto
pub fnc text(mut HttpExchange exchange, int status, String body) -> Future<void>

val reply = spin.text(take! request, 200, body);    // text answers the request
val reply = spin.text(borrow! request, 200, body);  // E_OWNERSHIP
```

Declare a parameter `rebind` when the function keeps it but does not change it,
and `mut` when it also changes it. The [implicit borrowing contract](https://github.com/atto-lang/atto-spec/blob/main/language/implicit-argument-borrow-v1.md)
and [ownership chapter](https://github.com/atto-lang/atto-spec/blob/main/spec/04-ownership-and-memory.md)
define these rules.

A method receives `self` implicitly. When you write the receiver, prefer to give it
its own parentheses before the arguments:

```atto
name_of_mtd(int foo) -> void { }             // preferred: implicit self
name_of_mtd(mut self)(int foo) -> void { }   // the same receiver, written out
name_of_mtd(mut this)(int foo) -> void { }   // the receiver is named this
```

`name_of_mtd(mut self, int foo)` is also valid, but not preferred.

The receiver is not an argument, so it does not count toward overloading. All of the
forms above declare the same method, `name_of_mtd` with one argument, and a class can
declare only one of them. `name_of_mtd()` and `name_of_mtd(int foo)` are different
overloads. Constructors do not take a receiver.

The compiler works out from the body whether a method changes its object, so no method
here writes `mut self`. Calling a method that does, such as `Builder.route`, still needs a
writable builder. An interface method has no body, so it says `mut self` when it may write.

Java, LLVM and Cranelift allow only one constructor per class for now.

## Routes, middleware, and extraction

`builder.route(method, path, handler, pipeline_id, contract_id, operation_id)`
accepts any method supported by the router; `get` and `post` are conveniences.
Static, parameter, and wildcard matching, strict slash handling, HEAD fallback,
OPTIONS, 404, 405, and Allow synthesis come from the router.

`builder.use(hook)` registers supervisor middleware. The canonical `.atto`
API accepts an owned implementation of `spin.Middleware` from the public Spin module.
Each `handle(mut HttpExchange request): bool` call borrows the exchange
exclusively for that invocation. Historical `.ores` callers use the
`Fnc<bool(borrow HttpExchange)>` registration API.
Hooks run in registration order after routing metadata/captures are attached,
including for framework-generated errors and OPTIONS. On an unmatched request,
`operation_id` is set **before** middleware to `spin.404`, `spin.405`,
`spin.414`, or `spin.204` (automatic OPTIONS), with pipeline/contract IDs
set to -1. A request path with a decoded `.` or `..` segment is malformed: it
gets HTTP 400 before any hook runs, like invalid UTF-8. Middleware must apply any global security policy independently of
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

`spin.text`, `spin.html`, `spin.render_html`, `spin.json` and `spin.redirect`
consume the claimed exchange. Finish reading the body and setting headers
before transferring the request. Await the returned future for completion.
The actor can no longer read the request or send another response.

```atto
val Future<void> response = spin.text(take! request, 200, body);
await response;
```

Middleware borrows the exchange with `mut` so the dispatcher can continue
after the hook returns. The JSON helper expects serialized JSON. Native respond/start/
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
AttoLang, not a compiler test double.
The Graal tests execute the Atto guest on the JVM and require clean compiler and dependency checkouts at the pinned revisions.
The launcher also rejects compiler revisions differing from `SOURCE_REF`, dirty
compiler or dependency trees, modified/staged/untracked Spin application sources,
any worktree or index substitution of the committed `SOURCE_REF` blob, and
router and telemetry submodule pointers that differ from the committed `HEAD` gitlink
(including index-only substitutions). The
`bash scripts/test-preflight.sh` regression uses local mock repositories; it
checks preflight logic, **not** AttoLang guest execution. These checks establish
source checkout admission, not provenance of prebuilt Java class files or a
successful native CI run. Record exact run/job/step evidence separately. [docs/VALIDATION.md](docs/VALIDATION.md)
records local checks and CI activation requirements; [docs/BENCHMARK.md](docs/BENCHMARK.md) records the baseline.
[docs/PROGRESS.md](docs/PROGRESS.md) tracks the fifteen implementation steps.

The pinned Graal runtime uses JDK HTTP/1.1. TLS termination, HTTP/2, WebSockets, multipart,
compression, JSON codecs, and signed cookies are outside this draft. Request
limits and JVM-wide parser/connection defaults are described in the runtime's
HTTP_SERVER.md; they must be configured before JDK HTTP server initialization
when embedding in another host. No automatic handler retry is performed.

## Backend compatibility

See [the compiler compatibility contract](docs/BACKENDS.md) for pinned Java/LLVM
revisions, reproducible checks, and unsupported features.

The [native application parity workflow](.github/workflows/native-spin.yml)
builds exact public LLVM, Cranelift, and .NET compiler trees. Both native Rust
compiler lanes link the same pinned native runtime. Each lane checks the source
inventory, executes the independent package consumer and router goldens, then
runs the real HTTP, rendering, mixed-actor, six-profile, and profiled/sustained
pool suites on one and four configured shared carriers. The workflow preserves
source revisions, native object or NativeAOT build receipts, and executed guest
logs for review. It runs on pull requests, main updates and manual dispatch.
Java has its own job there: the pinned compiler turns the HTTP programs into native
executables with GraalVM Native Image, without a JVM or a JIT at run time, and the same
HTTP, rendering, mixed-actor and actor-profile clients run on one and four carriers.
The direct Java classfile and hosted Graal jobs also run the profiled pooled
server. Each execution mode uses the same Rust client at one and four control
workers. Each run must return 128 complete traces with 11 timings apiece and
retire all 129 requests, including the shutdown request. These correctness
checks are separate from the sustained throughput benchmark.

For a local compiler built from the same exact checkout, use
`scripts/replay-native-portable.sh BACKEND SPIN_SHA COMPILER_DIR COMPILER_SHA
ABSOLUTE_ADAPTER RECEIPT_DIR` with the corresponding compiler adapter and cache
variables configured as in `scripts/ci-native-portable.sh`. The fixed-workload
pooled checks validate worker identity, sampled telemetry and retirement;
controlled comparative performance uses the separate sustained workload below.

## Reusable workers and sustained load

See [reusable request actors](docs/REUSABLE_ACTORS.md) for
`http.handler("Worker").pooled(32)` and three-minute keep-alive load tests.

## Repository ownership

Spin is maintained at [atto-lang/atto-spin](https://github.com/atto-lang/atto-spin).
Use canonical `.atto` sources and the declared package dependencies for new
applications. Historical `.ores` fixtures and earlier benchmark receipts remain
available for compatibility and reproducibility. Managed production deployments
and tenancy are owned by [atto-co](https://github.com/atto-co).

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

Follow [Passing arguments and receivers](#passing-arguments-and-receivers) for ownership markers. Use `val` for a stable writable builder or claimed exchange. The December 14 [local binding v2 amendment](https://github.com/atto-lang/atto-spec/blob/main/spec/27-implicit-const-and-const-mut.md) makes local `val` equivalent to `const mut`. In parameter declarations, `mut` permits writes through the reference and `rebind` permits reassignment of the parameter itself.

The rendering example (`examples/render.atto`) prints its loopback port at startup and serves the same escaped page at `/page?name=Alice` through an isolated actor and `/page/shared?name=Alice` through a shared-scheduled actor. Both use `susp receive`, claim their own exchange, and create a fresh page through the same imported renderer. Responses report the actor mode in `X-Actor-Mode`. The examples use the canonical isolated actor declaration.
