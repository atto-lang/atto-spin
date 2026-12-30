#!/usr/bin/env bash
# Source-side admission only: this does not attest previously built class files.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
: "${ORESLANG_SOURCE_DIR:?Set ORESLANG_SOURCE_DIR to the pinned compiler checkout}"
[[ -d "$ORESLANG_SOURCE_DIR" ]] || { echo 'Compiler checkout does not exist' >&2; exit 65; }
source_dir="$(cd "$ORESLANG_SOURCE_DIR" && pwd -P)"
expected="$(cat "$root/SOURCE_REF")"
[[ "$expected" =~ ^[0-9a-f]{40}$ ]] || { echo 'Invalid SOURCE_REF' >&2; exit 65; }
# The checked-in pin is authoritative. Neither worktree nor index overrides
# may select a different compiler revision at launch time.
[[ ! -L "$root/SOURCE_REF" ]] || { echo 'SOURCE_REF must not be a symlink' >&2; exit 65; }
committed_ref="$(git -C "$root" show HEAD:SOURCE_REF 2>/dev/null)" || { echo 'Cannot inspect committed SOURCE_REF' >&2; exit 65; }
[[ "$expected" == "$committed_ref" ]] || { echo 'SOURCE_REF differs from committed tree' >&2; exit 65; }
committed_pin_blob="$(git -C "$root" rev-parse 'HEAD:SOURCE_REF' 2>/dev/null)" || { echo 'Cannot inspect committed SOURCE_REF blob' >&2; exit 65; }
staged_pin_blob="$(git -C "$root" rev-parse ':SOURCE_REF' 2>/dev/null)" || { echo 'Cannot inspect staged SOURCE_REF blob' >&2; exit 65; }
[[ "$staged_pin_blob" == "$committed_pin_blob" ]] || { echo 'SOURCE_REF index differs from committed tree' >&2; exit 65; }
source_top="$(git -C "$source_dir" rev-parse --show-toplevel 2>/dev/null)" || { echo 'Cannot inspect compiler checkout root' >&2; exit 65; }
[[ "$(cd "$source_top" && pwd -P)" == "$source_dir" ]] || { echo 'Compiler must be its own Git checkout root' >&2; exit 65; }
source_head="$(git -C "$source_dir" rev-parse --verify HEAD 2>/dev/null)" || { echo 'Cannot inspect compiler revision' >&2; exit 65; }
[[ "$source_head" == "$expected" ]] || { echo 'Compiler revision differs from SOURCE_REF' >&2; exit 65; }
source_status="$(git -C "$source_dir" status --porcelain --untracked-files=all)" || { echo 'Cannot inspect compiler checkout status' >&2; exit 65; }
[[ -z "$source_status" ]] || { echo 'Compiler checkout must be clean' >&2; exit 65; }

project_top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" || { echo 'Cannot inspect Spin checkout root' >&2; exit 65; }
[[ "$(cd "$project_top" && pwd -P)" == "$root" ]] || { echo 'Spin must be its own Git checkout root' >&2; exit 65; }
check_dependency_pin() {
  local relative=$1 label=$2 lower_label=$3 checkout="$root/$1" top status expected staged actual mode kind
  [[ -d "$checkout" ]] || { echo "$label submodule is not initialized" >&2; exit 65; }
  top="$(git -C "$checkout" rev-parse --show-toplevel 2>/dev/null)" || { echo "Cannot inspect ${lower_label} checkout root" >&2; exit 65; }
  [[ "$(cd "$top" && pwd -P)" == "$checkout" ]] || { echo "$label must be its own Git checkout root" >&2; exit 65; }
  status="$(git -C "$checkout" status --porcelain --untracked-files=all)" || { echo "Cannot inspect ${lower_label} checkout status" >&2; exit 65; }
  [[ -z "$status" ]] || { echo "$label checkout must be clean" >&2; exit 65; }
  read -r mode kind expected _ < <(git -C "$root" ls-tree HEAD -- "$relative")
  [[ "$mode" == 160000 && "$kind" == commit && "$expected" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid committed ${lower_label} gitlink" >&2; exit 65; }
  staged="$(git -C "$root" rev-parse ":$relative" 2>/dev/null)" || { echo "Cannot inspect ${lower_label} index gitlink" >&2; exit 65; }
  [[ "$staged" == "$expected" ]] || { echo "$label index gitlink differs from committed tree" >&2; exit 65; }
  actual="$(git -C "$checkout" rev-parse --verify HEAD 2>/dev/null)" || { echo "Cannot inspect ${lower_label} revision" >&2; exit 65; }
  [[ "$actual" == "$expected" ]] || { echo "$label revision differs from committed gitlink" >&2; exit 65; }
}

check_dependency_pin dependencies/http-routing Router router
check_dependency_pin dependencies/otel Otel otel

# The compiler/dependency pins alone do not attest the Spin sources under test.
# Ignore submodule worktrees here because each dependency is checked above.
project_status="$(git -C "$root" status --porcelain --untracked-files=all --ignore-submodules=all)" || {
  echo 'Cannot inspect Spin checkout status' >&2
  exit 65
}
[[ -z "$project_status" ]] || { echo 'Spin checkout must be clean' >&2; exit 65; }
