#!/usr/bin/env bash
# Exercise one pinned JVM lane, independently of Java Native Image.
set -euo pipefail
[[ $# == 2 ]] || { echo 'usage: check-jvm-profiles.sh java-classfile|graal CHECKOUT' >&2; exit 64; }
cd "$(dirname "${BASH_SOURCE[0]}")/.."
backend=$1
compiler="$(cd "$2" && pwd -P)"
export SPIN_JAVA_CHECKOUT="$compiler"
case "$backend" in
    graal)
        repository=atto-source.graal
        pin="$(git show HEAD:GRAAL_RUNTIME_REF)"
        [[ $(cat GRAAL_RUNTIME_REF) == "$pin" ]]
        ;;
    java-classfile)
        repository=atto-source.java
        pin="$(git show HEAD:JAVA_AOT_REF)"
        [[ $(cat JAVA_AOT_REF) == "$pin" && $pin != "$(git show HEAD:GRAAL_RUNTIME_REF)" ]]
        [[ "$(git -C "$compiler" rev-parse 'HEAD^{tree}')" == "${COMPILER_TREE:?}" ]]
        ;;
    *) exit 64 ;;
esac
verify() {
    local origin
    origin="$(git -C "$compiler" remote get-url origin)"
    case "${origin%.git}" in
        "https://github.com/atto-lang/$repository"|"git@github.com:atto-lang/$repository"|"ssh://git@github.com/atto-lang/$repository") ;;
        *) echo "Expected atto-lang/$repository for $backend" >&2; exit 65 ;;
    esac
    [[ $pin =~ ^[a-f0-9]{40}$ && "$(git -C "$compiler" rev-parse HEAD)" == "$pin" ]]
    [[ -z "$(git -C "$compiler" status --porcelain --untracked-files=all --ignore-submodules=none)" ]]
    [[ -z "$(git status --porcelain --untracked-files=all --ignore-submodules=none)" ]]
}
verify
printf 'backend=%s repository=%s compiler=%s tree=%s spin=%s\n' "$backend" "$repository" "$pin" \
    "$(git -C "$compiler" rev-parse 'HEAD^{tree}')" "$(git rev-parse HEAD)"
if [[ $backend == graal ]]; then
    export SPIN_JAVA_SHA="$pin"
    adapter="$PWD/scripts/adapters/graal-guest.sh"
    output="$(mktemp -d "${RUNNER_TEMP:?}/spin-truffle.XXXXXX")"
    export SPIN_GRAAL_PROFILE_DIR="$output"
    javac -proc:none -cp "$compiler/target/classes:$(cat "$compiler/target/classpath.txt")" \
        -d "$output" verification/SpinGraalGuest.java
    trap 'if [[ -f $output/runtime.log ]]; then cat "$output/runtime.log"; fi' EXIT
else
    output="$(mktemp -d "${RUNNER_TEMP:?}/spin-classfile.XXXXXX")"
    export SPIN_JAVA_CLASSES="$output/programs"
    adapter="$output/java-classfile"
    rustc --edition=2021 -D warnings --test scripts/adapters/java-classfile.rs -o "$output/tests"
    "$output/tests"
    rustc --edition=2021 -D warnings scripts/adapters/java-classfile.rs -o "$adapter"
    for source in tests/{server,profiled-concurrent-server}.atto examples/{render,mixed,unary_http,serial_concurrent,pooled_http}.atto; do
        "$adapter" --prepare "$source"
    done
    (cd "$SPIN_JAVA_CLASSES" && find . -name '*.class' -print0 | xargs -0 sha256sum)
fi
bash scripts/check-native-profiles.sh "$backend" "$adapter"
if [[ $backend == graal ]]; then
    # Four Rust profiles, one mixed server and three actor programs per setting.
    for workers in 1 4; do
        [[ $(grep -c " workers=$workers$" "$output/runtime.log") == 8 ]]
    done
    [[ $(wc -l < "$output/runtime.log") -eq 16 ]]
fi
verify
