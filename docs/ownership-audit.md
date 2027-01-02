# Ownership at the Spin API boundary

Review of the active Atto tree at ca37efcbc820b48c88a6df2a7dd1de11bc65329a. The legacy .ores examples are a separate dialect. The signature check runs over all tracked .atto files, including examples and tests.

| Declaration | Permission and reason |
| --- | --- |
| Middleware.handle | A mutable loan allows middleware to edit the exchange during the synchronous call. Implementations must release it before returning. |
| Binding and Application constructors | Each rebind parameter is moved into a field. Scalar pipeline and contract identifiers are copied. |
| Binding.prepare | The mutable exchange receives route parameters. The pattern stays with the binding. |
| Binding.dispatch, Application.dispatch and framework_reply | The exchange is routed, prepared and dispatched once. Framework replies also set the route. |
| Builder.use | The registry takes the middleware hook. |
| Builder.route, get and post | The handler is transferred. The caller keeps its path because registration copies the pattern. |
| text, html, render_html, json and redirect | The exchange is consumed by the response or forwarded with take!. Headers may be written before responding. Body strings and the HTML page only need reads. |
| HTML factories and bounded renderer | Child nodes and byte input remain readable. Only the output array passed to emit_octet is mutable. |
| FrameworkResponse.receive | Reads a mailbox token, claims a fresh request, sets headers and awaits the response. The mail parameter needs no write or rebind permission. |
| Telemetry, status and route queries | Read scalar inputs and expose values without transferring a handler. |

No parameter in the reviewed public API needs both local reassignment and referent mutation. A new operation that stores an input must also have tests for an invalid loan and caller reuse after transfer.

The [Java native job](https://github.com/atto-lang/atto-spin/actions/runs/53221703055/job/164813662379) built nine native programs and passed the HTTP suite at one and four carriers. Each configuration exercised eight shared and eight isolated guests.

## Direct compiler and Truffle replay

The native Java job runs the load, unprofiled pool, profiled pool and sustained
pool programs on one and four carriers. Each must respond to real loopback
requests and report zero active exchanges after shutdown. The two actor pools
are checked independently from the profiling samples. The Rust client also
runs the profiled concurrent and pooled programs. To repeat the four fixed
workloads with the prepared Java adapter, run
`python3 -B tests/native-pooled-replay.py --include-unprofiled` with
`ORESLANG_COMPILER` pointing to that adapter.

Run `bash scripts/check-jvm-pins.sh` to check the committed Java and Graal
revision files. The two Truffle jobs may share a Graal revision. Each must
remain distinct from Java AOT. The job that builds each checkout verifies
its source revision separately.
