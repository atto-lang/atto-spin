#!/usr/bin/env bash
# Exercise the same actual Spin sources and wire oracles with any pinned native backend.
set -euo pipefail
[[ $# == 6 ]] || { echo 'usage: replay-native-portable.sh BACKEND SPIN_SHA COMPILER_DIR COMPILER_SHA ABSOLUTE_ADAPTER RECEIPT_DIR' >&2; exit 64; }
backend=$1
spin_sha=$2
compiler_root="$(cd "$3" && pwd -P)"
compiler_sha=$4
adapter=$5
mkdir -p "$6"
output="$(cd "$6" && pwd -P)"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
[[ "$adapter" == /* && -x "$adapter" && "$spin_sha" =~ ^[0-9a-f]{40}$ && "$compiler_sha" =~ ^[0-9a-f]{40}$ ]]
deadline="$(command -v timeout || command -v gtimeout)"
run() { "$deadline" --kill-after=10s 300s "$@"; }
# Only preparation includes a cold compiler build or NativeAOT publication.
# Keep the existing guest execution and socket readiness limits.
build_seconds=${SPIN_NATIVE_BUILD_SECONDS:-300}
[[ "$build_seconds" =~ ^[1-9][0-9]{0,3}$ ]] || {
    echo 'SPIN_NATIVE_BUILD_SECONDS must be 1 through 9999' >&2
    exit 64
}
prepare_command() {
    local status
    "$deadline" --kill-after=10s "${build_seconds}s" "$@" || {
        status=$?
        if [[ "$status" == 124 ]]; then
            echo "Native preparation exceeded ${build_seconds}s for ${source:-unknown source}" >&2
        fi
        return "$status"
    }
}

verify_checkout() {
    local directory=$1 revision=$2
    test "$(git -C "$directory" rev-parse --show-toplevel)" = "$directory"
    test "$(git -C "$directory" rev-parse HEAD)" = "$revision"
    test -z "$(git -C "$directory" status --porcelain --untracked-files=all --ignore-submodules=none)"
}
verify_checkout "$root" "$spin_sha"
verify_checkout "$compiler_root" "$compiler_sha"
verify_dependency() {
    local dependency=$1 expected_url=$2 revision
    test "$(git -C "$root" config --file .gitmodules --get "submodule.dependencies/$dependency.url")" = "$expected_url"
    revision="$(git -C "$root" rev-parse "HEAD:dependencies/$dependency")"
    verify_checkout "$root/dependencies/$dependency" "$revision"
    printf '%s_commit=%s\n%s_tree=%s\n' "$dependency" "$revision" "$dependency" "$(git -C "$root/dependencies/$dependency" rev-parse 'HEAD^{tree}')"
}
{
    printf 'spin_commit=%s\nspin_tree=%s\ncompiler_commit=%s\ncompiler_tree=%s\nadapter_blob=%s\n' \
        "$spin_sha" "$(git -C "$root" rev-parse 'HEAD^{tree}')" "$compiler_sha" \
        "$(git -C "$compiler_root" rev-parse 'HEAD^{tree}')" "$(git hash-object -- "$adapter")"
    verify_dependency http-routing https://github.com/atto-lang/atto-http-routing.git
    verify_dependency otel https://github.com/atto-lang/atto-otel.git
} | tee "$output/source-identity.txt"

case "$backend" in
    cranelift) cache=${ATTO_CRANELIFT_REPLAY_CACHE:?} ;;
    llvm) cache=${ATTO_LLVM_NOMINAL_CACHE:?} ;;
    net) cache=${ATTO_NET_SOURCE_CACHE:?}; : "${ATTO_NET_SOURCE_RID:?}" ;;
    *) echo 'Unknown native backend' >&2; exit 65 ;;
esac
mkdir -p "$cache"
# Preserve full link/source receipts on failure as well as on successful replay.
collect_receipts() {
    python3 -B - "$cache" "$output/native-build-receipts" <<'PY'
from pathlib import Path
import shutil
import sys
cache, target = map(Path, sys.argv[1:])
for name in ('build-receipt.json', 'source-receipt.json', 'executed-source-objects.jsonl'):
    for source in cache.rglob(name):
        dest = target / source.relative_to(cache)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, dest)
PY
}
trap collect_receipts EXIT

# Publish each actual executable once. Socket readiness deadlines measure the
# guest startup, never a cold compiler build or NativeAOT link. The adapters
# authenticate each source again and verify the resulting cached executable.
prepare_net() {
    set -e # The caller's $(...) clears errexit; a failed check or build must stop here.
    local source=$1 graph package tree target binary receipt
    receipt="$(prepare_command "$adapter" --check --platform=server "$source")" || return "$?"
    graph="$(printf '%s\n' "$receipt" | python3 -c 'import json,sys; print(json.load(sys.stdin)["graph_sha256"])')"
    [[ "$graph" =~ ^[0-9a-f]{64}$ ]]
    package="$(python3 - "$source" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).resolve()
print(next(parent for parent in source.parents if (parent / '.atto.pkg.toml').is_file()))
PY
)"
    tree="$(git -C "$compiler_root" rev-parse 'HEAD^{tree}')"
    target="$cache/$tree-$graph-$ATTO_NET_SOURCE_RID"
    binary="$target/AttoGuest"
    if ! python3 - "$target" "$compiler_sha" "$tree" "$graph" "$ATTO_NET_SOURCE_RID" <<'PY'
from pathlib import Path
import hashlib, json, sys
path, commit, tree, graph, rid = sys.argv[1:]
path = Path(path)
try:
    receipt = json.loads((path / 'build-receipt.json').read_text())
    digest = hashlib.sha256((path / 'AttoGuest').read_bytes()).hexdigest()
except (OSError, ValueError):
    sys.exit(1)
sys.exit(not (receipt.get('compiler_worktree_clean') and
              receipt.get('compiler_commit') == commit and receipt.get('compiler_tree') == tree and
              receipt.get('graph_sha256') == graph and receipt.get('rid') == rid and
              receipt.get('native_binary_sha256') == digest))
PY
    then
        prepare_command python3 -B "$compiler_root/verification/build-native-source.py" "$ATTO_NET_SOURCE_RID" "$source" --root "$package" --out "$target" >&2
    fi
    test -x "$binary"
    printf '%s\n' "$binary"
}
prepare() {
    local source=$1 executable
    if [[ "$backend" == net ]]; then
        executable="$(prepare_net "$source")"
    else
        executable="$(prepare_command "$adapter" --platform=server --build-only "$source")"
    fi
    test -x "$executable"
    # Print the exact object/native executable provenance for the CI replay.
    printf 'source=%s\n' "$source"
    python3 - "$executable" <<'PY'
import hashlib, sys
from pathlib import Path
binary = Path(sys.argv[1])
print(f'native_binary={binary} sha256={hashlib.sha256(binary.read_bytes()).hexdigest()}')
PY
}
(
    cd "$root"
    for source in \
        tests/fixtures/alloc-budget-growth-v2.atto \
        tests/fixtures/alloc-budget-growth-monotonic-v6.atto \
        tests/fixtures/escape-reserve-composition-v7.atto \
        tests/fixtures/html-text-width-v1.atto \
        tests/builder_contracts_20261101.atto tests/bounded_html_text.atto \
        tests/budget_growth_v2.atto tests/html_render.atto verification/html_text.atto \
        tests/server.atto tests/profiled-concurrent-server.atto tests/profiled-pooled-server.atto \
        tests/sustained-pool-server.atto examples/mixed.atto examples/render.atto \
        examples/unary_http.atto examples/serial_concurrent.atto examples/pooled_http.atto \
        dependencies/http-routing/tests/router_semantics.atto dependencies/http-routing/tests/guest_*.atto; do
        prepare "$root/$source"
    done
) 2>&1 | tee "$output/native-publish.log"

export ORESLANG_COMPILER="$adapter" ORESLANG_BIN="$adapter"
for carriers in 1 4; do
    export ATTO_ROOT_CARRIERS="$carriers"
    log="$output/portable-$carriers.log"
    bash "$root/scripts/check-portable-server.sh" "$backend" "$spin_sha" "$compiler_root" "$compiler_sha" "$adapter" 2>&1 | tee "$log"
    python3 - "$log" <<'PY'
import re, sys
from pathlib import Path
text = Path(sys.argv[1]).read_text()
receipt = re.search(r'SPIN_LOCAL_CANDIDATE_TESTS_PASS programs=(\d+) modules=(\d+) linked_executed=(\d+) linked_blocked_not_executed=(\d+)', text)
router = re.search(r'ROUTER_CANDIDATE_GOLDENS_PASS=(\d+)', text)
if not receipt or not router:
    raise SystemExit('Missing native portable or router execution receipt')
programs, modules, linked, blocked = map(int, receipt.groups())
if programs < 22 or modules < 6 or linked < 4 or blocked or int(router[1]) < 29:
    raise SystemExit('Incomplete Spin native source inventory or router golden execution')
PY
    run python3 -B "$root/tests/native-pooled-replay.py" 2>&1 | tee "$output/pooled-$carriers.log"
    printf 'NATIVE_SPIN_APPLICATION_PASS backend=%s carriers=%s\n' "$backend" "$carriers"
done
run bash "$root/scripts/check-native-profiles.sh" "$backend" "$adapter" 2>&1 | tee "$output/rust-profiles.log"
verify_checkout "$root" "$spin_sha"
verify_checkout "$compiler_root" "$compiler_sha"
