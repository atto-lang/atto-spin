#!/usr/bin/env bash
# Each variant checks a private copy of the same package graph.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
export SPIN_TIMEOUT
SPIN_TIMEOUT="$(command -v timeout || command -v gtimeout)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
rustc --edition=2021 -D warnings --test "$root/tests/response-ownership.rs" -o "$work/tests"
"$work/tests"
rustc --edition=2021 -D warnings "$root/tests/response-ownership.rs" -o "$work/check"
"$work/check" "$root" "$1" "$work/package"
