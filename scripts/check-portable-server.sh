#!/usr/bin/env bash
# Candidate replay only. Caller-provided adapters are trusted inputs, not build provenance.
set -euo pipefail
die() { printf 'Spin candidate replay: %s\n' "$*" >&2; exit 1; }
[[ $# == 5 ]] || die 'usage: check-portable-server.sh BACKEND SPIN_SHA COMPILER_DIR COMPILER_SHA ABSOLUTE_ADAPTER'
backend=$1
spin_sha=$2
compiler_dir=$3
compiler_sha=$4
adapter=$5
case "$backend" in java|llvm|cranelift|net) ;; *) die 'unknown backend';; esac
[[ $spin_sha =~ ^[0-9a-f]{40}$ && $compiler_sha =~ ^[0-9a-f]{40}$ ]] || die 'full commit SHAs required'
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
compiler_dir="$(cd "$compiler_dir" && pwd -P)"
[[ $adapter == /* && -f $adapter && -x $adapter ]] || die 'absolute executable adapter required'
deadline="$(command -v timeout || command -v gtimeout)" || die 'GNU timeout or gtimeout required'
run() { "$deadline" --kill-after=10s 300s "$@"; }
verify_checkout() {
  local dir=$1 expected=$2 top head dirty submodules line
  top="$(git -C "$dir" rev-parse --show-toplevel)" || die 'cannot identify checkout'
  [[ "$(cd "$top" && pwd -P)" == "$dir" ]] || die 'checkout root required'
  head="$(git -C "$dir" rev-parse HEAD)" || die 'cannot identify commit'
  [[ $head == "$expected" ]] || die 'unexpected commit'
  dirty="$(git -C "$dir" status --porcelain --untracked-files=all --ignore-submodules=none)" || die 'cannot inspect worktree'
  [[ -z $dirty ]] || die 'dirty checkout'
  submodules="$(git -C "$dir" submodule status --recursive)" || die 'cannot inspect submodules'
  while IFS= read -r line; do
    [[ -z $line || $line == ' '* ]] || die 'uninitialized or mismatched submodule'
  done <<< "$submodules"
}
verify_checkout "$root" "$spin_sha"
verify_checkout "$compiler_dir" "$compiler_sha"
adapter_hash="$(git hash-object -- "$adapter")"
printf 'BACKEND=%s\nSPIN_HEAD=%s\nCOMPILER_HEAD=%s\nADAPTER_GIT_BLOB=%s\n' "$backend" "$spin_sha" "$compiler_sha" "$adapter_hash"
cd "$root"
inventory="$(mktemp)"
trap 'rm -f "$inventory"' EXIT
git ls-files -z -- '*.atto' > "$inventory"
modules=0
programs=0
failed=0
blocked=0
linked_executed=0
while IFS= read -r -d '' path; do
  [[ -f $path && ! -L $path ]] || die "missing or symlinked source: $path"
  case "$path" in
    src/*|examples/render_support/page.atto)
      printf 'MODULE (checked through imports): %s\n' "$path"
      modules=$((modules + 1))
      ;;
    tests/fixtures/alloc-budget-growth-v2.atto|tests/fixtures/alloc-budget-growth-monotonic-v6.atto|tests/fixtures/escape-reserve-composition-v7.atto|tests/fixtures/html-text-width-v1.atto)
      # The historical positive corpus is distinct from the supported Spin server
      # profile. Never turn an arbitrary compiler rejection into a passing guest.
      # For the one reviewed pin, assert the precise absent-module diagnostic,
      # report BLOCKED explicitly, and require execution on other revisions.
      printf 'LINKED CANDIDATE: %s\n' "$path"
      status=0
      diagnostic="$(run "$adapter" --check --platform=server "$root/$path" 2>&1)" || status=$?
      if [[ $status -eq 0 ]]; then
        run "$adapter" --platform=server "$root/$path"
        linked_executed=$((linked_executed + 1))
        printf 'LINKED_GUEST_PASS: %s\n' "$path"
      else
        missing="unknown compiler-owned atto.alloc module 'atto.alloc/budget_growth_v2'"
        if [[ $path == tests/fixtures/html-text-width-v1.atto ]]; then
          missing="unknown compiler-owned atto.core module 'atto.core/utf8_width_v1'"
        fi
        if [[ $backend == java && $compiler_sha == 59ae3089fa4b349c35e56d83994dfdf1a64aacf5 && $status -eq 1 && "$diagnostic" == *"$missing"* ]]; then
          printf 'LINKED_GUEST_BLOCKED_NOT_EXECUTED: %s (%s)\n' "$path" "$diagnostic"
          blocked=$((blocked + 1))
        else
          printf '%s\n' "$diagnostic" >&2
          failed=$((failed + 1))
        fi
      fi
      ;;
    examples/*|tests/*|verification/html_text.atto|verification/http_text_actor.atto|verification/http_unary_actor.atto)
      printf 'CHECK: %s\n' "$path"
      if ! run "$adapter" --check --platform=server "$root/$path"; then
        failed=$((failed + 1))
      fi
      programs=$((programs + 1))
      ;;
    *) die "unclassified guest source: $path";;
  esac
done < "$inventory"
[[ $modules -gt 0 && $programs -gt 0 ]] || die 'empty source inventory'
for required in examples/route_budget.atto tests/builder_contracts_20261101.atto tests/html_render.atto tests/server.atto verification/html_text.atto; do
  git ls-files --error-unmatch -- "$required" >/dev/null || die "missing required fixture: $required"
done
run "$adapter" --platform=server "$root/tests/builder_contracts_20261101.atto"
bounded_output="$(run "$adapter" --platform=server "$root/tests/bounded_html_text.atto")"
[[ $bounded_output == BOUNDED_HTML_TEXT_GUEST_PASS ]] || die 'bounded HTML text guest receipt missing'
printf 'BOUNDED_HTML_TEXT_GUEST_PASS\n'
alloc_output="$(run "$adapter" --platform=server "$root/tests/budget_growth_v2.atto")"
[[ $alloc_output == ALLOC_BUDGET_V2_OK ]] || die 'allocation scalar guest receipt missing'
printf 'ALLOC_BUDGET_SCALAR_GUEST_PASS\n'
render_output="$(run "$adapter" --platform=server "$root/tests/html_render.atto")"
[[ $render_output == HTML_RENDER_OK ]] || die 'HTML golden output differs'
budget_status=0
run "$adapter" --platform=server "$root/examples/route_budget.atto" || budget_status=$?
[[ $budget_status -eq 4 ]] || die "route budget guest returned $budget_status, expected 4"
printf "%s\n" "ROUTE_BUDGET_GUEST_PASS=4"

text_status=0
run "$adapter" --platform=server "$root/verification/html_text.atto" || text_status=$?
[[ $text_status -eq 42 ]] || die "HTML text guest returned $text_status, expected 42"
printf 'HTML_TEXT_GUEST_PASS=42\n'
# Reuse the existing black-box HTTP suite and its current assertions. It starts
# the real guest through the same adapter; no new host substitute is provided.
export ORESLANG_COMPILER="$adapter"
export ORESLANG_BIN="$adapter"
run bash "$root/scripts/replay-router-candidate.sh" "$adapter" "$compiler_sha"
run bash "$root/scripts/replay-package-consumer.sh" "$adapter"
run python3 -B "$root/tests/response-ownership.py" "$adapter"
run python3 -B "$root/tests/integration.py"
run python3 -B "$root/tests/integration.py" --concurrent-profile
run python3 -B "$root/tests/render_dual_mode.py"
run bash "$root/tests/mixed-http.sh"
run bash "$root/tests/actor-profiles-http.sh"
verify_checkout "$root" "$spin_sha"
verify_checkout "$compiler_dir" "$compiler_sha"
[[ "$(git hash-object -- "$adapter")" == "$adapter_hash" ]] || die 'adapter changed during replay'
[[ $failed -eq 0 ]] || die "$failed of $programs entrypoint checks failed"
printf 'SPIN_LOCAL_CANDIDATE_TESTS_PASS programs=%s modules=%s linked_executed=%s linked_blocked_not_executed=%s\n' "$programs" "$modules" "$linked_executed" "$blocked"
printf 'NOT a backend qualification receipt: independently verify adapter, compiler build, target, artifacts and executed guest logs.\n'
