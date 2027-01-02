#!/usr/bin/env bash
# One HTTP client for native executables, direct JVM classes and hosted Truffle.
set -euo pipefail
[[ $# == 2 && $2 == /* && -x $2 ]] || { echo 'usage: check-native-profiles.sh BACKEND ABSOLUTE_ADAPTER' >&2; exit 64; }
backend=$1
adapter=$2
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
manifest="$root/tests/native-profiles/Cargo.toml"
export CARGO_TARGET_DIR="${RUNNER_TEMP:?}/spin-profile-tests"
case "$backend" in
    # The native portable adapter also publishes the profiled pool guest.
    llvm|cranelift|net) profiles=(server burst render concurrent pooled) ;;
    java|java-classfile|graal) profiles=(server burst render concurrent) ;;
    *) exit 64 ;;
esac
cd "$root"
bash tests/guest-port-test.sh
cargo test --locked --manifest-path "$manifest"
cargo build --locked --manifest-path "$manifest"
for carriers in 1 4; do
    export ATTO_ROOT_CARRIERS="$carriers"
    # OresMain reads ORES_CONTROL_WORKERS. The other adapters consume
    # ATTO_ROOT_CARRIERS, including the launcher for direct JVM classes.
    if [[ $backend == graal ]]; then export ORES_CONTROL_WORKERS="$carriers"; fi
    for profile in "${profiles[@]}"; do
        case "$profile" in
            server|burst) source=tests/server.atto ;;
            render) source=examples/render.atto ;;
            concurrent) source=tests/profiled-concurrent-server.atto ;;
            pooled) source=tests/profiled-pooled-server.atto ;;
        esac
        printf 'backend=%s carriers=%s profile=%s source=%s\n' "$backend" "$carriers" "$profile" "$source"
        "$CARGO_TARGET_DIR/debug/native-profiles" "$profile" "$adapter" \
            --platform=server --allow-net=127.0.0.1:0 "$root/$source"
    done
    case "$backend" in
        java-classfile|graal)
            for suite in mixed-http actor-profiles-http; do
                printf 'backend=%s carriers=%s profile=%s\n' "$backend" "$carriers" "$suite"
                ORESLANG_COMPILER="$adapter" bash "tests/$suite.sh"
            done
            printf 'SPIN_JVM_HTTP_PASS backend=%s carriers=%s suites=6\n' "$backend" "$carriers"
            ;;
    esac
done
