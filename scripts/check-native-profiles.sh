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
    llvm|cranelift|net|java|java-classfile|graal) ;;
    *) exit 64 ;;
esac
cd "$root"
bash tests/guest-port-test.sh
cargo test --locked --manifest-path "$manifest"
cargo build --locked --manifest-path "$manifest"
profiles=(server burst render concurrent pooled)
http_suites=(mixed-http actor-profiles-http)
client="$CARGO_TARGET_DIR/debug/native-profiles"
for carriers in 1 4; do
    export ATTO_ROOT_CARRIERS="$carriers"
    # OresMain reads ORES_CONTROL_WORKERS. The other adapters consume
    # ATTO_ROOT_CARRIERS, including the launcher for direct JVM classes.
    if [[ $backend == graal ]]; then export ORES_CONTROL_WORKERS="$carriers"; fi
    pooled_receipts=0
    for profile in "${profiles[@]}"; do
        case "$profile" in
            server|burst) source=tests/server.atto ;;
            render) source=examples/render.atto ;;
            concurrent) source=tests/profiled-concurrent-server.atto ;;
            pooled) source=tests/profiled-pooled-server.atto ;;
        esac
        printf 'backend=%s carriers=%s profile=%s source=%s\n' "$backend" "$carriers" "$profile" "$source"
        args=("$profile" "$adapter" --platform=server --allow-net=127.0.0.1:0 "$root/$source")
        if [[ $profile == pooled ]]; then
            "$client" "${args[@]}" | "$client" verify-pooled
            pooled_receipts=$((pooled_receipts + 1))
        else
            "$client" "${args[@]}"
        fi
    done
    [[ $pooled_receipts == 1 ]] || {
        echo "Expected one pooled receipt for $backend at $carriers carriers" >&2
        exit 1
    }
    case "$backend" in
        java-classfile|graal)
            for suite in "${http_suites[@]}"; do
                printf 'backend=%s carriers=%s profile=%s\n' "$backend" "$carriers" "$suite"
                ORESLANG_COMPILER="$adapter" bash "tests/$suite.sh"
            done
            printf 'SPIN_JVM_HTTP_PASS backend=%s carriers=%s suites=%s\n' \
                "$backend" "$carriers" "$((${#profiles[@]} + ${#http_suites[@]}))"
            ;;
    esac
done
