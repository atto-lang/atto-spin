#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
mkdir "$temp/scripts"
cp scripts/check-jvm-pins.sh "$temp/scripts/"
cd "$temp"
git init -q
commit() {
  git add -- *_REF
  git -c user.name=Test -c user.email=test@example.invalid commit -qm pins
}
reject() {
  if bash scripts/check-jvm-pins.sh >result 2>&1; then
    echo "Accepted invalid pin. Expected $1" >&2
    exit 1
  fi
  grep -qF "$1" result
}
printf '%040d\n' 1 >JAVA_AOT_REF
printf '%040d\n' 2 >GRAAL_RUNTIME_REF
cp GRAAL_RUNTIME_REF GRAAL_HOT_DEPLOY_REF
commit
bash scripts/check-jvm-pins.sh
for file in JAVA_AOT_REF GRAAL_RUNTIME_REF GRAAL_HOT_DEPLOY_REF; do
  printf '%040d\n' 3 >"$file"
  reject "$file differs"
  git add "$file"
  git show "HEAD:$file" >"$file"
  reject "$file differs"
  git restore --staged "$file"
  printf 'main\n' >"$file"
  reject "Invalid revision in $file"
  git restore "$file"
done
for file in GRAAL_RUNTIME_REF GRAAL_HOT_DEPLOY_REF; do
  cp JAVA_AOT_REF "$file"
  commit
  reject "Java AOT pin reused in $file"
  printf '%040d\n' 2 >"$file"
  commit
done
echo SPIN_JVM_PIN_TESTS_PASS
