#!/usr/bin/env bash
# Replay already published guests via the same checked exec adapters as CI.
set -euo pipefail
[[ $# == 2 && $2 == /* && -x $2 ]] || { echo 'usage: check-native-profiles.sh BACKEND ABSOLUTE_ADAPTER' >&2; exit 64; }
backend=$1
adapter=$2
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
manifest="$root/tests/native-profiles/Cargo.toml"
export CARGO_TARGET_DIR="${RUNNER_TEMP:?}/spin-profile-tests"
case "$backend" in
    java) profiles=(server render) ;; # The direct Java CI pin cannot yet lower the profiled dispatcher.
    llvm|cranelift|net) profiles=(server render concurrent) ;;
    *) exit 64 ;;
esac
cd "$root"
cargo test --locked --manifest-path "$manifest"
cargo build --locked --manifest-path "$manifest"
for carriers in 1 4; do
    export ATTO_ROOT_CARRIERS="$carriers"
    for profile in "${profiles[@]}"; do
        case "$profile" in
            server) source=tests/server.atto ;;
            render) source=examples/render.atto ;;
            concurrent) source=tests/profiled-concurrent-server.atto ;;
        esac
        printf 'backend=%s carriers=%s source=%s\n' "$backend" "$carriers" "$source"
        "$CARGO_TARGET_DIR/debug/native-profiles" "$profile" "$adapter" \
            --platform=server --allow-net=127.0.0.1:0 "$root/$source"
    done
done
