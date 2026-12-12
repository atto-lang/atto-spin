#!/usr/bin/env bash
# Candidate-only replay of the immutable router guest/golden pairs.
# This does not replace or certify the upstream historical SOURCE_REF suite.
set -euo pipefail
[[ $# == 2 ]] || { echo 'usage: replay-router-candidate.sh ABSOLUTE_ADAPTER COMPILER_SHA' >&2; exit 64; }
adapter=$1
compiler_sha=$2
[[ "$adapter" == /* && -f "$adapter" && -x "$adapter" && "$compiler_sha" =~ ^[0-9a-f]{40}$ ]] || exit 65
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
router="$root/dependencies/http-routing"
expected="$(git -C "$root" rev-parse HEAD:dependencies/http-routing)"
[[ "$(git -C "$router" rev-parse --show-toplevel)" == "$router" ]] || exit 65
[[ "$(git -C "$router" rev-parse HEAD)" == "$expected" ]] || exit 65
router_dirty="$(git -C "$router" status --porcelain --untracked-files=all --ignore-submodules=none)" || { echo 'Cannot inspect router checkout status' >&2; exit 65; }
[[ -z "$router_dirty" ]] || exit 65
historical="$(git -C "$router" show HEAD:SOURCE_REF)"
[[ "$historical" =~ ^[0-9a-f]{40}$ ]] || exit 65
printf 'ROUTER_HEAD=%s\nROUTER_HISTORICAL_COMPILER=%s\nROUTER_CANDIDATE_COMPILER=%s\n' "$expected" "$historical" "$compiler_sha"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
cd "$router"
count=0
check() {
  local guest=$1 golden=$2
  [[ -f "$guest" && ! -L "$guest" && -f "$golden" && ! -L "$golden" ]] || exit 65
  git ls-files --error-unmatch -- "$guest" "$golden" >/dev/null
  "$adapter" --check --platform=server "$router/$guest"
  "$adapter" --platform=server "$router/$guest" > "$tmp"
  diff -u "$golden" "$tmp"
  printf 'ROUTER_CANDIDATE_GOLDEN_PASS=%s\n' "$guest"
  count=$((count + 1))
}
check tests/router_semantics.atto tests/expected.txt
shopt -s nullglob
for guest in tests/guest_*.atto; do
  check "$guest" "${guest%.atto}.expected"
done
for golden in tests/guest_*.expected; do
  [[ -f "${golden%.expected}.atto" && ! -L "$golden" ]] || exit 65
done
[[ "$(git rev-parse HEAD)" == "$expected" ]] || exit 65
router_dirty="$(git status --porcelain --untracked-files=all --ignore-submodules=none)" || { echo 'Cannot inspect final router checkout status' >&2; exit 65; }
[[ -z "$router_dirty" ]] || exit 65
printf 'ROUTER_CANDIDATE_GOLDENS_PASS=%s\n' "$count"
