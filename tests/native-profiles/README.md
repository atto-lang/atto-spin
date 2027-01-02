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

The render example runs indefinitely, so the test terminates it after all pages
match. The other three profiles check graceful retirement. The fixed wire
inputs in `fixtures.rs` mirror the cases in `tests/transport_security.py`.
Keep the two sets synchronized when the contract changes.

Native CI runs the client after publishing the executables. Its adapters check
the cached programs and replace themselves with the guest process. Existing
ownership, source and HTTP checks still run. All four native compilers run
each profile with one and four root carriers. Truffle runs from `atto-source.graal` are separate
from direct Java AOT receipts.

The hosted JVM suite records the selected Truffle runtime in each guest
process, including the three actor programs. Expect eight launches per worker
setting. An optimizing runtime indicates that optimization is available.
It does not establish that any particular guest code was compiled.

On a busy machine, set `SPIN_GUEST_STARTUP_SECONDS` to a whole number of
seconds from 1 to 9999 for the first readiness line. The defaults are 15 for
server and burst, 30 for render and 20 for concurrent. The concurrent guest
announces its port first. The others print a marker before the port and keep
their original deadline for the second line. This setting leaves HTTP,
overload and shutdown deadlines unchanged.
