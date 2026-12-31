#!/usr/bin/env bash
# Origin CI builds exact public compiler/runtime sources before running the common native replay.
set -euo pipefail
: "${BACKEND:?}" "${COMPILER_REPOSITORY:?}" "${COMPILER_REVISION:?}" "${COMPILER_TREE:?}" "${SPIN_REVISION:?}" "${RUNNER_TEMP:?}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
output="$RUNNER_TEMP/spin-native-receipts"
compiler_root="$RUNNER_TEMP/spin-compiler"
runtime_root="$RUNNER_TEMP/spin-runtime"
cache="$RUNNER_TEMP/spin-native-cache"
mkdir -p "$output"

fetch_exact() {
    local repository="$1" revision="$2" tree="$3" destination="$4"
    [[ "$revision" =~ ^[0-9a-f]{40}$ && "$tree" =~ ^[0-9a-f]{40}$ ]]
    git init -q "$destination"
    git -C "$destination" remote add origin "https://github.com/atto-lang/$repository.git"
    git -C "$destination" fetch -q --depth=1 origin "$revision"
    git -C "$destination" checkout -q --detach FETCH_HEAD
    test "$(git -C "$destination" rev-parse HEAD)" = "$revision"
    test "$(git -C "$destination" rev-parse HEAD^{tree})" = "$tree"
    test -z "$(git -C "$destination" status --porcelain --untracked-files=all)"
}

case "$BACKEND:$COMPILER_REPOSITORY" in
    llvm:atto-source.llvm|cranelift:atto-source.cranelift|net:atto-source.net) ;;
    *) echo 'Invalid native compiler repository' >&2; exit 65 ;;
esac
test "$(git -C "$root" rev-parse HEAD)" = "$SPIN_REVISION"
fetch_exact "$COMPILER_REPOSITORY" "$COMPILER_REVISION" "$COMPILER_TREE" "$compiler_root"
if [[ "$BACKEND" != net ]]; then
    : "${RUNTIME_REVISION:?}" "${RUNTIME_TREE:?}"
    fetch_exact atto-source.llvm "$RUNTIME_REVISION" "$RUNTIME_TREE" "$runtime_root"
fi
{
    printf 'backend=%s\ncompiler=%s\ncompiler_tree=%s\n' "$BACKEND" "$COMPILER_REVISION" "$COMPILER_TREE"
    if [[ "$BACKEND" != net ]]; then
        printf 'runtime=%s\nruntime_tree=%s\n' "$RUNTIME_REVISION" "$RUNTIME_TREE"
        cargo --version
        "${CLANG:-clang}" --version
    else
        dotnet --info
    fi
} | tee "$output/compiler-identity.txt"

case "$BACKEND" in
    cranelift)
        (cd "$compiler_root" && cargo build --locked --bin orescranelift) 2>&1 | tee "$output/compiler-build.log"
        export ATTO_CRANELIFT_REPLAY_COMPILER_ROOT="$compiler_root"
        export ATTO_CRANELIFT_REPLAY_COMPILER_SHA="$COMPILER_REVISION"
        export ATTO_CRANELIFT_REPLAY_COMPILER_BINARY="$compiler_root/target/debug/orescranelift"
        export ATTO_CRANELIFT_REPLAY_RUNTIME_ROOT="$runtime_root"
        export ATTO_CRANELIFT_REPLAY_RUNTIME_SHA="$RUNTIME_REVISION"
        export ATTO_CRANELIFT_REPLAY_CACHE="$cache"
        adapter="$compiler_root/scripts/replay-cranelift-native.py"
        sha256sum "$ATTO_CRANELIFT_REPLAY_COMPILER_BINARY" | tee "$output/compiler-binary.sha256"
        ;;
    llvm)
        (cd "$compiler_root" && cargo build --locked --manifest-path nominal-compiler/Cargo.toml --bin atto-llvm) 2>&1 | tee "$output/compiler-build.log"
        export ATTO_LLVM_COMPILER_ROOT="$compiler_root"
        export ATTO_LLVM_NOMINAL_COMPILER="$compiler_root/nominal-compiler/target/debug/atto-llvm"
        export ATTO_LLVM_SOURCE_RUNTIME="$runtime_root"
        export ATTO_LLVM_NOMINAL_CACHE="$cache"
        adapter="$compiler_root/scripts/replay-native-nominal-source.py"
        sha256sum "$ATTO_LLVM_NOMINAL_COMPILER" | tee "$output/compiler-binary.sha256"
        ;;
    net)
        (cd "$compiler_root" && dotnet build compiler/Ores.Net.Compiler -c Release) 2>&1 | tee "$output/compiler-build.log"
        export ATTO_NET_SOURCE_RID=linux-x64
        export ATTO_NET_SOURCE_CACHE="$cache"
        adapter="$compiler_root/verification/run-native-source.py"
        ;;
esac
bash "$root/scripts/replay-native-portable.sh" "$BACKEND" "$SPIN_REVISION" "$compiler_root" "$COMPILER_REVISION" "$adapter" "$output"
