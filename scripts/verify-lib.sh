#!/usr/bin/env bash
# =============================================================================
# scripts/verify-lib.sh — shared tail for evidence runners (#3046)
#
# Contract tokens live in exactly ONE place: the plan's `## Evidence Contract`
# table. Runners must not hand-copy them; they source this library so that
#   * every artifact starts with a provenance line,
#   * every artifact ends with a machine-readable RESULT line,
#   * the artifact is reconciled against the contract before the run turns green.
#
# Usage:
#   . scripts/verify-lib.sh
#   verify_lib_provenance <issue>                       # first line of the artifact
#   verify_lib_emit TOKEN=VALUE                         # assert a token line
#   verify_lib_finish <issue> [--plan FILE] [--dir DIR] # reconcile + RESULT line
#
# Environment:
#   FIX_REF  commit to attribute the artifact to (default: HEAD). Must be an
#            ancestor of HEAD, otherwise the run is rejected (exit 2).
#
# Exit codes of verify_lib_finish: 0 pass, 1 contract violated, 2 usage/infra.
# Dependency policy (Decision Lock D6): repo-local only — never source anything
# under ~/.config/opencode from this file.
# =============================================================================

VERIFY_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

verify_lib_repo_root() {
  git -C "${VERIFY_LIB_DIR}" rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "$(dirname "$VERIFY_LIB_DIR")"
}

# verify_lib_commit — resolve the commit the artifact is attributed to.
verify_lib_commit() {
  local repo ref sha
  repo="$(verify_lib_repo_root)"
  ref="${FIX_REF:-HEAD}"
  if ! sha="$(git -C "$repo" rev-parse --verify "${ref}^{commit}" 2>/dev/null)"; then
    echo "ERROR: FIX_REF=$ref is not a commit in $repo" >&2
    return 2
  fi
  if [ "$ref" != "HEAD" ]; then
    if ! git -C "$repo" merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
      echo "ERROR: FIX_REF=$ref is not an ancestor of HEAD (stale artifact reference)" >&2
      return 2
    fi
  fi
  printf '%s\n' "$sha"
}

# verify_lib_dirty — true when tracked files are modified (untracked evidence
# artifacts do not count: they are produced by the run itself).
verify_lib_dirty() {
  local repo
  repo="$(verify_lib_repo_root)"
  if [ -n "$(git -C "$repo" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    printf 'true\n'
  else
    printf 'false\n'
  fi
}

# verify_lib_provenance <issue> — print the mandatory first artifact line.
verify_lib_provenance() {
  local issue="${1:-}" repo sha short dirty
  repo="$(verify_lib_repo_root)"
  if ! sha="$(verify_lib_commit)"; then return 2; fi
  short="$(git -C "$repo" rev-parse --short=12 "$sha")"
  dirty="$(verify_lib_dirty)"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$dirty"
  [ -n "$issue" ]
}

# verify_lib_emit TOKEN=VALUE — print a contract token line (form validated).
verify_lib_emit() {
  local entry="${1:-}"
  case "$entry" in
    [A-Z]*)
      if printf '%s' "$entry" | grep -qE '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$'; then
        printf '%s\n' "$entry"
        return 0
      fi
      ;;
  esac
  echo "EMIT_INVALID:$entry" >&2
  return 1
}

# verify_lib_result PASS|FAIL — print the mandatory last artifact line.
verify_lib_result() {
  case "${1:-}" in
    pass|PASS) printf 'RESULT: PASS\n'; return 0 ;;
    fail|FAIL) printf 'RESULT: FAIL\n'; return 1 ;;
    *) echo "ERROR: verify_lib_result expects pass|fail" >&2; return 2 ;;
  esac
}

# verify_lib_finish <issue> [--plan FILE] [--dir DIR]
# Reconcile the artifact(s) against the contract, then print the RESULT line.
verify_lib_finish() {
  local issue="${1:-}" plan="" dir="" arg out rc
  shift || true
  plan="docs/evidence/${issue}/plan.md"
  while [ $# -gt 0 ]; do
    case "$1" in
      --plan) plan="${2:-}"; shift 2 ;;
      --dir) dir="${2:-}"; shift 2 ;;
      *) echo "ERROR: verify_lib_finish: unknown argument: $1" >&2; return 2 ;;
    esac
  done

  if [ -z "$issue" ]; then
    echo "ERROR: verify_lib_finish requires an issue number" >&2
    return 2
  fi
  if [ ! -r "$plan" ]; then
    echo "ERROR: contract plan not readable: $plan" >&2
    return 2
  fi

  local args=(--plan "$plan" --issue "$issue" --verify)
  [ -n "$dir" ] && args+=(--dir "$dir")

  out="$(bash "$VERIFY_LIB_DIR/contract-tokens.sh" "${args[@]}" 2>&1)"
  rc=$?
  printf '%s\n' "$out"

  if [ "$rc" = "2" ]; then
    echo "ERROR: contract-tokens.sh usage/infrastructure failure (rc=2)" >&2
    return 2
  fi
  if [ "$rc" != "0" ]; then
    verify_lib_result fail
    return 1
  fi
  verify_lib_result pass
}
