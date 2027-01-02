#!/usr/bin/env bash
# The two Graal jobs may select the same Truffle revision. Both must be
# independent of Java's direct compiler. Job launchers verify actual sources.
set -euo pipefail
cd "$(dirname "$0")/.."
for pin in JAVA_AOT_REF GRAAL_RUNTIME_REF GRAAL_HOT_DEPLOY_REF; do
  [[ -f $pin && ! -L $pin ]] || { echo "Expected regular file $pin" >&2; exit 1; }
  [[ $(wc -c < "$pin") -eq 41 ]] && grep -Eq '^[0-9a-f]{40}$' "$pin" &&
    [[ $(cat "$pin") != 0000000000000000000000000000000000000000 ]] || {
    echo "Invalid revision in $pin" >&2
    exit 1
  }
  blob=$(git rev-parse "HEAD:$pin")
  [[ $(git rev-parse ":$pin") == "$blob" && $(git hash-object --no-filters "$pin") == "$blob" ]] || {
    echo "$pin differs from its committed value" >&2
    exit 1
  }
done
for pin in GRAAL_RUNTIME_REF GRAAL_HOT_DEPLOY_REF; do
  [[ $(cat "$pin") != "$(cat JAVA_AOT_REF)" ]] || { echo "Java AOT pin reused in $pin" >&2; exit 1; }
done
echo 'SPIN_JVM_PINS_PASS'
