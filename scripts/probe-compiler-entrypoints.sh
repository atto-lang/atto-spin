#!/usr/bin/env bash
# Compile-only diagnostics. Never execute guests or grant network authority.
set -euo pipefail
[[ $# == 2 ]] || { echo 'usage: bash scripts/probe-compiler-entrypoints.sh graal|java|llvm|llvm-cpp|cranelift|net /absolute/compiler-launcher' >&2; exit 64; }
backend=$1
compiler=$2
case "$backend" in graal|java|llvm|llvm-cpp|cranelift|net) ;; *) exit 64;; esac
[[ $compiler == /* && -f $compiler && -x $compiler ]] || exit 64
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
deadline="$(command -v timeout || command -v gtimeout)" || {
  echo 'GNU timeout or gtimeout required' >&2
  exit 69
}
work="$(mktemp -d)"
work="$(cd "$work" && pwd -P)"
trap 'rm -rf -- "$work"' EXIT
cd "$root"
git ls-files -z -- 'examples/*.atto' 'tests/*.atto' 'verification/html_text.atto' 'verification/http_text_actor.atto' 'verification/http_unary_actor.atto' > "$work/inventory"
printf 'pub fnc main(): int { return 42; }\n' > "$work/control.atto"

check() {
  local source=$1 profile=$2
  local -a args=()
  case "$backend" in
    graal|java) args=(--check --platform=server "$source");;
    llvm) args=("$source" -o "$work/probe.ll" --emit-llvm);;
    llvm-cpp) args=(--check "$source");;
    cranelift) args=(check "$source");;
    net)
      if [[ $profile == spin ]]; then
        args=(check-modules "$source" --root "$root")
      else
        args=(check "$source")
      fi
      ;;
  esac
  rm -f -- "$work/probe.ll"
  "$deadline" --kill-after=5s 90s "$compiler" "${args[@]}" || return "$?"
  if [[ $backend == llvm && ! -s "$work/probe.ll" ]]; then
    echo 'FAIL missing LLVM output' >&2
    return 1
  fi
}

printf 'CONTROL %s\n' "$backend"
check "$work/control.atto" scalar || { echo 'FAIL scalar compiler control' >&2; exit 1; }
passed=0
failed=0
while IFS= read -r -d '' path; do
  [[ -f $path && ! -L $path ]] || exit 65
  [[ $path != examples/render_support/page.atto ]] || continue
  printf '\nPROBE %s %s\n' "$backend" "$path"
  if check "$root/$path" spin; then
    passed=$((passed + 1))
  else
    status=$?
    printf 'FAIL compiler exit=%s\n' "$status"
    failed=$((failed+1))
  fi
done < "$work/inventory"
printf 'COMPILE_ONLY backend=%s passed=%s failed=%s guest_execution=NOT_EXECUTED\n' "$backend" "$passed" "$failed"
[[ $passed -gt 0 && $failed == 0 ]]
