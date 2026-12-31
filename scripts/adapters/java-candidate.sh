#!/usr/bin/env bash
# Canonical Java candidate adapter. Does not change legacy SOURCE_REF.
set -euo pipefail
: "${SPIN_JAVA_CHECKOUT:?Set SPIN_JAVA_CHECKOUT to the reviewed canonical compiler checkout}"
: "${SPIN_JAVA_SHA:?Set SPIN_JAVA_SHA to the full compiler commit SHA}"
[[ $SPIN_JAVA_SHA =~ ^[0-9a-f]{40}$ ]] || exit 65
src="$(cd "$SPIN_JAVA_CHECKOUT" && pwd -P)"
[[ "$(git -C "$src" rev-parse --show-toplevel)" == "$src" ]] || exit 65
[[ "$(git -C "$src" rev-parse HEAD)" == "$SPIN_JAVA_SHA" ]] || exit 65
dirty="$(git -C "$src" status --porcelain --untracked-files=all --ignore-submodules=none)"
[[ -z $dirty ]] || exit 65
java_bin="${SPIN_JAVA_BIN:-java}"
[[ -f "$src/target/classes/dev/oreslang/launcher/OresMain.class" && -s "$src/target/classpath.txt" ]] || {
  echo 'Build the reviewed compiler from clean sources with Maven first' >&2; exit 69;
}
expected="$(sed -n 's:.*<graalvm.version>\(.*\)</graalvm.version>.*:\1:p' "$src/pom.xml")"
version="$("$java_bin" -version 2>&1)"
if [[ -z "$expected" || "$version" != *"GraalVM $expected+"* ]]; then
  printf 'The Java candidate adapter requires GraalVM %s, the Truffle version the compiler pins. Found:\n%s\n' "$expected" "$version" >&2
  exit 65
fi
classpath="$(cat "$src/target/classpath.txt")"
if [[ "$classpath" != *"/truffle-runtime/$expected/truffle-runtime-$expected.jar"* ]]; then
  echo 'Compiler classpath must use the exact pinned Truffle runtime' >&2
  exit 65
fi
exec "$java_bin" --enable-native-access=ALL-UNNAMED -cp "$src/target/classes:$classpath" dev.oreslang.launcher.OresMain "$@"
