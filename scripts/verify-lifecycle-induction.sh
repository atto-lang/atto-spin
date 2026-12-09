#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
command -v z3 >/dev/null
z3 --version
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
z3 -smt2 "$root/verification/lifecycle-induction-v3.smt2" > "$tmp"
diff -u "$root/verification/lifecycle-induction-v3.expected" "$tmp"
cat "$tmp"
echo SPIN_ABSTRACT_LIFECYCLE_INDUCTION_PASS
