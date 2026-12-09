#!/usr/bin/env bash
# Compile-only diagnostics. Never execute guests or grant network authority.
set -euo pipefail
[[ $# == 2 ]] || { echo 'usage: bash scripts/probe-compiler-entrypoints.sh java|llvm|cranelift|net /absolute/compiler-launcher' >&2; exit 64; }
backend=$1
compiler=$2
case "$backend" in java|llvm|cranelift|net) ;; *) exit 64;; esac
[[ $compiler == /* && -f $compiler && -x $compiler ]] || exit 64
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
deadline="$(command -v timeout || command -v gtimeout)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$root"
git ls-files -z -- 'examples/*.atto' 'tests/*.atto' > "$work/inventory"
passed=0
failed=0
while IFS= read -r -d '' path; do
  [[ -f $path && ! -L $path ]] || exit 65
  rm -f -- "$work/probe.ll"
  case "$backend" in
    java) args=(--check --platform=server "$root/$path");;
    llvm) args=("$root/$path" -o "$work/probe.ll" --emit-llvm);;
    cranelift|net) args=(check "$root/$path");;
  esac
  printf '\nPROBE %s %s\n' "$backend" "$path"
  if "$deadline" --kill-after=5s 90s "$compiler" "${args[@]}"; then
    if [[ $backend == llvm && ! -s "$work/probe.ll" ]]; then
      echo 'FAIL missing LLVM output'; failed=$((failed+1))
    else
      passed=$((passed+1))
    fi
  else
    status=$?
    printf 'FAIL compiler exit=%s\n' "$status"
    failed=$((failed+1))
  fi
done < "$work/inventory"
printf 'COMPILE_ONLY backend=%s passed=%s failed=%s guest_execution=NOT_EXECUTED\n' "$backend" "$passed" "$failed"
[[ $passed -gt 0 && $failed == 0 ]]
