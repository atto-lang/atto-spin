# Spin HTTP guest tests

Build the test client with Rust and point it at a real compiled guest. The test
starts its own child and connects only to the loopback port announced by that
child. All arguments after the executable are passed to the guest verbatim.

```sh
export CARGO_TARGET_DIR="$(mktemp -d)"
cargo test --locked --manifest-path tests/native-profiles/Cargo.toml
cargo build --locked --manifest-path tests/native-profiles/Cargo.toml
"$CARGO_TARGET_DIR/debug/native-profiles" server /absolute/path/to/AttoGuest --allow-net-listen=127.0.0.1:0
```

| Mode | Source | Required result |
| --- | --- | --- |
| server | `tests/server.atto` | 126 functional and 25 wire checks, including zero active exchanges at shutdown |
| burst | `tests/server.atto` | 20 bursts of eight clients making 10 requests each, all 1,600 bodies and actor modes correct, 800 distinct shared request IDs, zero active at stop |
| render | `examples/render.atto` | 16 exact HTML responses in each actor mode, including escaped and multibyte text |
| concurrent | `tests/profiled-concurrent-server.atto` | 32 routing events, overlapping requests, 33 accepted and completed including stop, zero active or rejected |
| pooled | `tests/profiled-pooled-server.atto` | 128 requests across 16 clients, 64 per actor domain, one first use per worker, 11 measurements per trace, 129 completed including stop |

The render example runs indefinitely, so the test terminates it after all pages
match. The other profiles check graceful retirement. The fixed wire
inputs in `fixtures.rs` mirror the cases in `tests/transport_security.py`.
Keep the two sets synchronized when the contract changes.

Native CI runs the client after publishing the executables. Its adapters check
the cached programs and replace themselves with the guest process. Existing
ownership, source and HTTP checks still run. The LLVM, Cranelift and .NET
portable adapters also publish the profiled pool guest. They run all five
profiles with one and four root carriers. Java and Graal currently prepare
the first four profiles. Hosted Truffle results are separate from direct
Java AOT receipts.

For an isolated replay, pass `pooled` and the compiled profiled pool guest.
The client requests shutdown after the last response, without adding a
sleep. It waits for exit and checks the complete output. An incomplete
trace reports its request ID and missing phases. Worker reuse is checked
independently of the order in which clients receive their replies.
