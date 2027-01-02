#!/usr/bin/env bash
# Real guest code-unit replay; no replacement of Spin's historical compiler pin.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
[[ $# == 1 ]] || exit 64
src="$(cd "$1" && pwd -P)"
pin="$(git -C "$root" show HEAD:GRAAL_HOT_DEPLOY_REF)"
[[ "$pin" =~ ^[0-9a-f]{40}$ ]]
[[ "$(git -C "$src" rev-parse HEAD)" == "$pin" ]]
[[ -z "$(git -C "$src" status --porcelain --untracked-files=all --ignore-submodules=none)" ]]
[[ ! -L "$src/target" ]]
(cd "$src" && mvn -B -ntp -q -DskipTests clean package org.apache.maven.plugins:maven-dependency-plugin:3.7.0:build-classpath -Dmdep.outputFile=target/classpath.txt)
cp="$src/target/classes:$(cat "$src/target/classpath.txt")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
javac --add-modules jdk.httpserver -cp "$cp" -d "$out" "$root/verification/hot-deploy/SpinHotDeploy.java" "$root/verification/hot-deploy/SpinAtomicRelease.java"
printf 'SPIN_HEAD=%s\nHOT_DEPLOY_COMPILER_HEAD=%s\n' "$(git -C "$root" rev-parse HEAD)" "$pin"
java --enable-native-access=ALL-UNNAMED --add-modules jdk.httpserver -Dpolyglot.engine.WarnInterpreterOnly=false -cp "$out:$cp" SpinHotDeploy "$root/examples/hot-deploy"

java --enable-native-access=ALL-UNNAMED --add-modules jdk.httpserver -Dpolyglot.engine.WarnInterpreterOnly=false -cp "$out:$cp" SpinAtomicRelease "$root/examples/hot-deploy"
