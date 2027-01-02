#!/usr/bin/env bash
# Builds the pinned Java compiler, then Spin's HTTP programs as native executables, and runs the
# original HTTP clients against them. The other Spin programs run on the JVM in spec-tip-graal.yml.
set -euo pipefail
mode=${1:-native}
case "$mode" in native|java-classfile) ;; *) exit 64 ;; esac
: "${SPIN_REVISION:?}" "${RUNNER_TEMP:?}" "${JAVA_HOME:?}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
COMPILER_REVISION="$(git -C "$root" show HEAD:JAVA_AOT_REF)"
compiler="$RUNNER_TEMP/spin-java-compiler"
output="$RUNNER_TEMP/spin-native-receipts"
mkdir -p "$output"
[[ $COMPILER_REVISION =~ ^[0-9a-f]{40}$ ]]
git init -q "$compiler"
git -C "$compiler" fetch -q --depth=1 https://github.com/atto-lang/atto-source.java.git "$COMPILER_REVISION"
git -C "$compiler" checkout -q --detach FETCH_HEAD

verify_checkouts() {
  test "$(git -C "$compiler" rev-parse HEAD)" = "$COMPILER_REVISION"
  test "$(git -C "$compiler" rev-parse 'HEAD^{tree}')" = "${COMPILER_TREE:?}"
  test "$(git -C "$root" rev-parse HEAD)" = "$SPIN_REVISION"
  test -z "$(git -C "$compiler" status --porcelain --untracked-files=all)"
  test -z "$(git -C "$root" status --porcelain --untracked-files=all --ignore-submodules=none)"
}
verify_checkouts
execution=direct-aot
if [[ $mode == java-classfile ]]; then execution=java-classfile; fi
printf 'compiler=atto-source.java execution=%s commit=%s tree=%s\n' "$execution" "$COMPILER_REVISION" "$COMPILER_TREE" | tee "$output/compiler-identity.txt"
(
  cd "$compiler"
  bash scripts/verify-native-image-component-version.sh
  mvn -B -ntp -q -DskipTests clean package org.apache.maven.plugins:maven-dependency-plugin:3.7.0:build-classpath -Dmdep.outputFile=target/classpath.txt
  sh scripts/build-native-thread.sh
) 2>&1 | tee "$output/compiler-build.log"

if [[ $mode == java-classfile ]]; then
  bash "$root/scripts/check-jvm-profiles.sh" java-classfile "$compiler" 2>&1 | tee "$output/classfile-profiles.log"
  verify_checkouts
  exit
fi

export SPIN_JAVA_CHECKOUT="$compiler" SPIN_JAVA_NATIVE_CACHE="$RUNNER_TEMP/spin-native-cache"
export ORESLANG_COMPILER="$root/scripts/adapters/java-native.sh"
cd "$root"
programs=(tests/server tests/profiled-concurrent-server examples/mixed examples/render examples/unary_http examples/serial_concurrent examples/pooled_http
  tests/sustained-pool-server tests/load-server tests/pooled-server tests/profiled-pooled-server)
for program in "${programs[@]}"; do
  guest="$(timeout 900 "$ORESLANG_COMPILER" --platform=server --build-only "$root/$program.atto")"
  file -b "$guest" | grep -q 'ELF.*executable\|Mach-O.*executable'
  printf 'source=%s native_binary=%s\n' "$program.atto" "$(git hash-object --no-filters "$guest")"
done 2>&1 | tee "$output/native-publish.log"

run() { timeout --kill-after=10s 300s "$@"; }
for carriers in 1 4; do
  export ATTO_ROOT_CARRIERS="$carriers"
  {
    run bash scripts/check-response-ownership.sh "$ORESLANG_COMPILER"
    run python3 -B tests/integration.py
    run python3 -B tests/render_dual_mode.py
    run bash tests/mixed-http.sh
    run bash tests/actor-profiles-http.sh
    run python3 -B tests/native-pooled-replay.py --include-unprofiled
  } 2>&1 | tee "$output/http-$carriers.log"
  for receipt in SPIN_RESPONSE_OWNERSHIP_PASS SPIN_DUAL_RENDER_GUEST_PASS SPIN_MIXED_GUEST_PASS SPIN_ACTOR_PROFILES_GUEST_PASS; do
    test "$(grep -cF "$receipt" "$output/http-$carriers.log")" -eq 1
  done
  # One integration result and exactly one receipt per additional executable.
  test "$(grep -cF '"result": "PASS"' "$output/http-$carriers.log")" -eq 5
  for fixture in load-server pooled-server profiled-pooled-server sustained-pool-server; do
    test "$(grep -cF "\"fixture\": \"$fixture.atto\"" "$output/http-$carriers.log")" -eq 1
  done
  printf 'NATIVE_SPIN_HTTP_PASS backend=java carriers=%s\n' "$carriers"
done
run bash scripts/check-native-profiles.sh java "$ORESLANG_COMPILER" 2>&1 | tee "$output/rust-profiles.log"
verify_checkouts
