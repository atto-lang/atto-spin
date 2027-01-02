#!/usr/bin/env bash
# Builds a Spin HTTP program with the pinned Java compiler as one native executable and runs it.
# No JVM runs at guest run time, and the build refuses run-time compilation.
set -euo pipefail
: "${SPIN_JAVA_CHECKOUT:?Set SPIN_JAVA_CHECKOUT to the built Java compiler checkout}"
: "${SPIN_JAVA_NATIVE_CACHE:?Set SPIN_JAVA_NATIVE_CACHE to a directory for the executables}"
: "${JAVA_HOME:?Set JAVA_HOME to the GraalVM release the compiler pins}"
mode=run
grants=()
source=
for argument in "$@"; do
  case "$argument" in
    --check) mode=check ;;
    --build-only) mode=build ;;
    --platform=server) ;;
    --allow-net=*) grants+=("$argument") ;;
    -*) echo "java-native: unknown option $argument" >&2; exit 64 ;;
    *) [[ -z $source ]] || { echo 'java-native: one source expected' >&2; exit 64; }; source=$argument ;;
  esac
done
[[ -f $source ]] || { echo 'usage: java-native.sh [--check|--build-only] --platform=server [--allow-net=HOST:PORT] SOURCE.atto' >&2; exit 64; }
source="$(cd "$(dirname "$source")" && pwd -P)/$(basename "$source")"
compiler="$(cd "$SPIN_JAVA_CHECKOUT" && pwd -P)"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
library=
for candidate in "$compiler"/target/native/liboresthread.{so,dylib}; do
  [[ -f $candidate ]] && library=$candidate
done
[[ -n $library && -s $compiler/target/classpath.txt ]] || { echo 'java-native: build the compiler checkout first' >&2; exit 69; }
classpath="$(cat "$compiler/target/classpath.txt")"

# Match the compiler's native-aot profile. NativeBuildMode captures both properties at image build time.
image_options=(
  --no-fallback
  -H:+UnlockExperimentalVMOptions -H:+EnforceMaxRuntimeCompileMethods -H:MaxRuntimeCompileMethods=0
  -H:+UseCompressedReferences -H:-UnlockExperimentalVMOptions
  -Dores.native.ref-mode=compressed32 -Dores.native.build-mode=aot
  --initialize-at-build-time=dev.oreslang.runtime.NativeBuildMode
  "--initialize-at-run-time=dev.oreslang.runtime.TraceParent\$RuntimeEntropy,dev.oreslang.runtime.MonotonicTimerDriver\$Holder"
)
# The caller verifies clean revisions. Also distinguish the exact path, GraalVM release and image flags.
release="$(git hash-object --no-filters "$JAVA_HOME/release")"
profile="$(printf '%s\0' "${source#"$root"/}" "$release" "${image_options[@]}" "${NATIVE_IMAGE_OPTIONS:-}" | git hash-object --stdin)"
folder="$SPIN_JAVA_NATIVE_CACHE/$(git -C "$compiler" rev-parse HEAD)-$(git -C "$root" rev-parse HEAD)-$profile"
guest="$folder/guest"

lower() { # CLASSES_DIRECTORY: prints the name of the main class
  local entry
  entry="$("$JAVA_HOME/bin/java" --enable-native-access=ALL-UNNAMED -cp "$compiler/target/classes:$classpath" \
    dev.oreslang.compiler.HttpRootAotCli "$source" "$1")"
  [[ $entry =~ ^dev\.oreslang\.generated\.HttpRoot_[0-9a-f]{64}$ ]] || { echo "java-native: unexpected compiler output: $entry" >&2; exit 65; }
  printf '%s\n' "$entry"
}

build() {
  local work entry version name jar image_classpath
  mkdir -p "$SPIN_JAVA_NATIVE_CACHE"
  work="$(mktemp -d "$SPIN_JAVA_NATIVE_CACHE/build.XXXXXX")"
  entry="$(lower "$work/classes")"
  version="$(sed -n 's:.*<graalvm.version>\(.*\)</graalvm.version>.*:\1:p' "$compiler/pom.xml")"
  # The image holds the lowered program and the runtime. Of the Truffle jars it needs only the API.
  image_classpath="$work/classes:$compiler/target/classes"
  for name in truffle-api collections jniutils polyglot nativeimage word; do
    jar="$(tr ':' '\n' <<< "$classpath" | grep "/$name-$version\.jar$" || true)"
    [[ -f $jar ]] || { echo "java-native: $name $version is not on the compiler classpath" >&2; exit 65; }
    image_classpath+=":$jar"
  done
  (cd "$work" && "$JAVA_HOME/bin/native-image" "${image_options[@]}" -cp "$image_classpath" "$entry" guest) >&2
  [[ -x $work/guest ]] || { echo 'java-native: native-image did not produce an executable' >&2; exit 65; }
  mv "$work" "$folder"
}

if [[ $mode == check ]]; then
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  lower "$work/classes" >/dev/null
  exit
fi
[[ -x $guest ]] || build
if [[ $mode == build ]]; then
  printf '%s\n' "$guest"
  exit
fi
exec "$guest" "-Dores.thread.native.path=$library" "-Dores.runtime.control.parallelism=${ATTO_ROOT_CARRIERS:-1}" ${grants[@]+"${grants[@]}"}
