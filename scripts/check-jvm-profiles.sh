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
        pin="$(git show HEAD:GRAAL_RUNTIME_REF)"
        [[ $(cat GRAAL_RUNTIME_REF) == "$pin" ]]
        ;;
    java-classfile)
        pin="$(git show HEAD:JAVA_AOT_REF)"
        [[ $(cat JAVA_AOT_REF) == "$pin" && $pin != "$(git show HEAD:GRAAL_RUNTIME_REF)" ]]
        [[ "$(git -C "$compiler" rev-parse 'HEAD^{tree}')" == "${COMPILER_TREE:?}" ]]
        ;;
    *) exit 64 ;;
esac
verify() {
    [[ $pin =~ ^[a-f0-9]{40}$ && "$(git -C "$compiler" rev-parse HEAD)" == "$pin" ]]
    [[ -z "$(git -C "$compiler" status --porcelain --untracked-files=all --ignore-submodules=none)" ]]
    [[ -z "$(git status --porcelain --untracked-files=all --ignore-submodules=none)" ]]
}
verify
printf 'backend=%s compiler=%s tree=%s spin=%s\n' "$backend" "$pin" \
    "$(git -C "$compiler" rev-parse 'HEAD^{tree}')" "$(git rev-parse HEAD)"
if [[ $backend == graal ]]; then
    export SPIN_JAVA_SHA="$pin"
    adapter="$PWD/scripts/adapters/graal-guest.sh"
else
    output="$(mktemp -d "${RUNNER_TEMP:?}/spin-classfile.XXXXXX")"
    export SPIN_JAVA_CLASSES="$output/programs"
    adapter="$output/java-classfile"
    rustc --edition=2021 -D warnings --test scripts/adapters/java-classfile.rs -o "$output/tests"
    "$output/tests"
    rustc --edition=2021 -D warnings scripts/adapters/java-classfile.rs -o "$adapter"
    for source in tests/{server,profiled-concurrent-server,profiled-pooled-server}.atto examples/{render,mixed,unary_http,serial_concurrent,pooled_http}.atto; do
        "$adapter" --prepare "$source"
    done
    (cd "$SPIN_JAVA_CLASSES" && find . -name '*.class' -print0 | xargs -0 sha256sum)
fi
bash scripts/check-native-profiles.sh "$backend" "$adapter"
verify
