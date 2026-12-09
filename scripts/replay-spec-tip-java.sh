#!/usr/bin/env bash
# Candidate only. Preserve the historical SOURCE_REF and its receipt.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
[[ $# == 1 ]] || { echo 'usage: replay-spec-tip-java.sh CLEAN_JAVA_CHECKOUT' >&2; exit 64; }
cd "$root"
spin_sha="$(git rev-parse --verify HEAD)"
pin="$(git show HEAD:JAVA_SPEC_TIP_REF)"
spec="$(git show HEAD:SPEC_TIP_REF)"
[[ "$pin" =~ ^[0-9a-f]{40}$ && "$spec" =~ ^[0-9a-f]{40}$ ]] || exit 65
[[ "$(cat JAVA_SPEC_TIP_REF)" == "$pin" && "$(cat SPEC_TIP_REF)" == "$spec" ]] || exit 65
src="$(cd "$1" && pwd -P)"
[[ "$(git -C "$src" rev-parse --show-toplevel)" == "$src" ]] || exit 65
[[ "$(git -C "$src" rev-parse HEAD)" == "$pin" ]] || exit 65
[[ -z "$(git -C "$src" status --porcelain --untracked-files=all --ignore-submodules=none)" ]] || exit 65
[[ -z "$(git status --porcelain --untracked-files=all --ignore-submodules=none)" ]] || exit 65
[[ ! -L "$src/target" ]] || exit 65
java_bin="${SPIN_JAVA_BIN:-java}"
version="$("$java_bin" -version 2>&1)"
grep -Eq '^(openjdk|java) version "25([.+" ]|$)' <<< "$version" || exit 65
(cd "$src" && mvn -B -ntp -q -DskipTests clean package dependency:build-classpath -Dmdep.outputFile=target/classpath.txt)
[[ -f "$src/target/classes/dev/oreslang/launcher/OresMain.class" && -s "$src/target/classpath.txt" ]] || exit 69
printf 'SPEC_TARGET_HEAD=%s\nSPIN_TREE=%s\nCOMPILER_TREE=%s\n' "$spec" "$(git rev-parse HEAD^{tree})" "$(git -C "$src" rev-parse HEAD^{tree})"
"$java_bin" -version
mvn -version
sha256sum "$src/target/classes/dev/oreslang/launcher/OresMain.class" "$src/target/classpath.txt"
export SPIN_JAVA_CHECKOUT="$src" SPIN_JAVA_SHA="$pin" SPIN_JAVA_BIN="$java_bin"
exec bash "$root/scripts/check-portable-server.sh" java "$spin_sha" "$src" "$pin" "$root/scripts/adapters/java-candidate.sh"
