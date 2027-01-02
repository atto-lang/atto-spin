# Sustained pooled Spin actor benchmark

This is a **proposed, opt-in Java/GraalVM runtime path** based on `http.handler(type).pooled(pool_size)`.
Each route owns up to `pool_size` persistent request actors, shared or private.
Each actor handles multiple HTTP exchanges sequentially; do not call `self.end()`
after each request. Fresh actor routes still use `http.handler`.

The benchmark targets 100, 1,000, or 10,000 concurrent HTTP/1.1 clients (subject to runner limits),
and sends a continuous closed-loop stream of requests for **180 seconds per
mode and concurrency** (six independent trials = 18 minutes minimum).
It compiles the tracked canonical `tests/sustained-pool-server.atto` without creating any untracked source and exercises `/pooled/shared` and `/pooled/isolated`. The pool size (100) and admission capacity (10000) are committed fixture settings; changing them requires a reviewed source commit and new proof, not a dirty worktree override.

It reports the mean and p50/p95/p99 response time per request, completed
responses/second, response validation failures, and actor creation and
reuse counts. Each latency starts at the request write. Percentiles use
the ordered timings of verified responses, rounded to 0.001 ms. The
client reports each failed attempt.

```bash
python3 scripts/test-sustained-client.py
python3 scripts/sustained-matrix.py --warmup 10 --duration 180 --concurrency 100,1000,10000 \
  --pool-size 100 --capacity 10000 --out /tmp/spin-sustained-run
```

Requires the clean pinned Java source and HTTP router, JDK 25, Maven, and
`ORESLANG_SOURCE_DIR`. Read the JSON metadata for exact source/compiler pins.
For large persistent-connection tests the runner supplies both
`-Djdk.httpserver.maxConnections=20000` and
`-Dsun.net.httpserver.maxIdleConnections=20000`. The latter avoids the JDK
HTTP server's default 200-idle-connection cache evicting keep-alive sockets;
without it an apparent failed request can instead be a closed idle socket.
That transport property is independent of bounded HTTP exchange admission and
is recorded in the benchmark metadata.
A GitHub runner may be CPU/memory/FD-limited at 10,000 open connections, and
100% success is an *acceptance metric*, not an assumed result. Keep malformed
responses, 503s, aborted connections, and timeouts visible. `--duration 180`
means 180s of request production after the configured warmup. Clients reuse
their connections across that boundary. A response belongs to the window
in which its request started, and tail requests can take additional time.
Warmup responses are verified and reconciled with the guest's final counters.
Latency uses only requests started during measurement. Throughput divides
those successes by the measurement time plus the final drain. The hosted
workflow publishes result, provenance, resource and validation JSON in its
`spin-graal-pooled-results` artifact.

## Client/server CPU attribution

`scripts/process_resources.py` samples the Java HTTP server PID and Python
load-generator PID independently using Linux `/proc` process CPU ticks, RSS,
and thread counts. Each trial emits `<tag>.resources.json` containing the
sampled aggregate CPU percentage (100% equals one logical CPU), peak RSS,
peak thread count, the cgroup CPU quota and CPU affinity.

This distinguishes gross CPU contention on the same GitHub-hosted runner,
but it is not a JVM profiler and does not isolate the machines. Socket-setup
warmup is included in the process-resource sampling interval but excluded from
HTTP response latency. Cross-run differences between independently provisioned
runners must not be attributed to actor kind without repeated matched trials.


### Exact runtime counter API correction (2026-11-12)

The pinned compiler exposes `HttpHandler.created` and `HttpHandler.reused`, **not** `HttpServer.pooled_created` or `HttpServer.pooled_reused`. The benchmark registers `http.handler(...).pooled(size)` for each actor kind, transfers each handler to the Spin builder, and reads separate shared/isolated counts through the owning `spin.Application.handler_created(index)` / `handler_reused(index)` accessors after graceful shutdown. The host regression rejects phantom reuse from an unexercised pool. This change was prompted by a real compiler failure on the first native smoke (run 43283406926); do not claim the old fixture executed.


### Ownership-safe pool telemetry

`Builder.get` takes ownership of the `HttpHandler`; caller aliases may not read `.created` or `.reused` after that move. Spin therefore adds read-only `Binding.created()/reused()` and `Application.handler_created(index)/handler_reused(index)` methods. Indices 1 and 3 refer to the pooled shared and isolated handlers registered by this fixed fixture. The methods report native counters without transferring or cloning handlers, and the compiler's ownership checker remains enabled. This is not an unsafe ref, cross-actor state leak, or monkey patch.

### Current compiler candidate replay

Use `--candidate-graal` with `SPIN_JAVA_CHECKOUT` and `SPIN_JAVA_SHA` matching committed `GRAAL_RUNTIME_REF`, after a clean compiler build. The default historical path requires `SOURCE_REF`. The pooled guest workflow runs a short shared/isolated smoke on PR changes and exposes an opt-in 180-second matrix with 10 seconds of warmup per trial. Each trial requires accepted = completed = all verified responses + one stop exchange and created + reused = all verified responses.

### Counter wire compatibility

The fixture preserves the existing six-value `POOL_COUNTERS` aggregate receipt used by `run-sustained-comparison.py`, then emits `POOL_ROUTE_COUNTERS_V1` with eight values. The matrix requires both and cross-checks aggregate counts against the route counts and identical transport counters; missing, duplicate, truncated or disagreeing receipts fail. This avoids silently changing the old reader's positional ABI.

## Recorded Java baseline on Linux x86-64

The four-CPU GitHub runner used Oracle GraalVM 25.3.4.1. Each trial spent 10
seconds warming up, followed by 180 seconds of request production. The run
pinned Spin `2a5d93ff576f358cf55facb8adc05b13673364bf` and the Java compiler
`c6b7098567bfe3cf25b6bfd10e0a7bbfb360c25f`. [Run and raw JSON](https://github.com/atto-lang/atto-spin/actions/runs/48995151136)

| Concurrent clients | Actor mode | Verified responses/s | p99 (ms) | HTTP 503s during measurement | Trial |
|---:|---|---:|---:|---:|---|
| 100 | Shared | 3,282 | 36.0 | 0 | Pass |
| 100 | Isolated | 3,418 | 34.2 | 0 | Pass |
| 1,000 | Shared | 3,228 | 332.4 | 0 | Pass |
| 1,000 | Isolated | 3,421 | 325.5 | 0 | Pass |
| 10,000 | Shared | 3,167 | 3,340.8 | 228 | Fail |
| 10,000 | Isolated | 3,328 | 3,143.2 | 345 | Fail |

The two 10,000-client trials failed the admission requirement. Including warmup,
the server rejected 364 shared and 515 isolated requests. All six trials drained
to zero active exchanges. Each row represents one trial. The 100-client and
1,000-client rows establish the first Linux checkpoints for a common workload.

### Tail latency receipt

The existing sustained client records `p50_ms`, `p95_ms`, `p99_ms`, `p999_ms`,
`latency_samples` and `latency_quantile_method=nearest_rank`. Each latency
sample corresponds to one successful measured response; warmup is excluded.
The matrix rejects missing/nonfinite/negative/unordered percentiles and mismatched
sample counts. P99.9 on fewer than 1,000 samples is a coarse descriptive value,
not a statistically qualified tail estimate. Closed-loop latency is not an
open-loop offered-load SLO measurement. Existing 503/admission and drain gates
remain unchanged. These fields do not retroactively qualify old artifacts.
