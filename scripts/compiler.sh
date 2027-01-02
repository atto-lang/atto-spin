#!/usr/bin/env bash
set -euo pipefail
: "${ORESLANG_SOURCE_DIR:?Set ORESLANG_SOURCE_DIR to the pinned oreslang-source.java checkout}"
java_bin="${ORES_JAVA:-java}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
bash "$root/scripts/check-pins.sh"
source_dir="$(cd "$ORESLANG_SOURCE_DIR" && pwd -P)"
if [[ ! -f "$source_dir/target/classpath.txt" ]]; then
  echo 'Build core with: mvn -q -DskipTests package org.apache.maven.plugins:maven-dependency-plugin:3.7.0:build-classpath -Dmdep.outputFile=target/classpath.txt' >&2
  exit 69
fi
# Actor state lives in native memory, so the guest cannot start without this library.
native_library=""
for candidate in "$source_dir"/target/native/liboresthread.{so,dylib}; do
  [[ -f "$candidate" ]] && native_library="$candidate"
done
if [[ -z "$native_library" ]]; then
  echo 'Build the native actor library in the compiler checkout with: sh scripts/build-native-thread.sh' >&2
  exit 69
fi
exec "$java_bin" --enable-native-access=ALL-UNNAMED "-Dores.thread.native.path=$native_library" \
  -cp "$source_dir/target/classes:$(cat "$source_dir/target/classpath.txt")" dev.oreslang.launcher.OresMain "$@"
