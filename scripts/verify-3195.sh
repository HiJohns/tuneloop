#!/usr/bin/env bash
# scripts/verify-3195.sh — evidence runner for #3195
# (stop tracking prepare.sh runtime symlinks; ignore them; document the bootstrap)
#
# Usage: bash scripts/verify-3195.sh <r1|r2|r3|r4|r5|r6|r7>
#
# Contract tokens live in docs/evidence/3195/plan.md (## Evidence Contract).
# Every subcommand writes docs/evidence/3195/R<N>-<slug>.txt, whose first line is
# the provenance line and whose last line is RESULT: PASS|FAIL (#3046).
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="34bcf066e343218e35022c6238947d31be2d22c0"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="7e6470f44f8805dccf1df85dca529a5bc29235bb"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2; exit 2 ;;
esac

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ERROR: not inside a git repository" >&2; exit 2
}
cd "$REPO_ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO_ROOT/scripts/verify-lib.sh"

ISSUE=3195
OUT_DIR="$REPO_ROOT/docs/evidence/$ISSUE"
GLOBAL_REPO="${GLOBAL_REPO:-$HOME/.config/opencode}"
CLONE="$REPO_ROOT/tmp/clone-3195"
mkdir -p "$OUT_DIR" "$REPO_ROOT/tmp"

# 29 ignorable prepare runtime symlinks (D1)
TARGETS=(
  prompts/instructions.md
  prompts/task-profiles.md
  prompts/instructions.core.md
  prompts/instructions.work.md
  prompts/instructions.analyze.md
  prompts/instructions.review.md
  prompts/instructions.fixreview.md
  prompts/instructions.probe.md
  start.sh
  scripts/opencode_gh.sh
  scripts/prepare.sh
  scripts/find_issue.sh
  scripts/escalation_router.sh
  scripts/escalation_causes.sh
  scripts/worktree-create.sh
  scripts/worktree-guard.sh
  scripts/cleanup-worktrees.sh
  scripts/cleanup-all-worktrees.sh
  scripts/holdon.sh
  scripts/work_deps.sh
  scripts/node_id.sh
  scripts/need_more.sh
  scripts/dep_graph.sh
  scripts/parent_children.sh
  scripts/non_pipeline.sh
  scripts/check_unlabeled.sh
  scripts/check_agent_labels.sh
  scripts/prune_agent_labels.sh
  scripts/escalate_analysis.sh
)

# 11 paths untracked by this issue (D1) + the deleted file
UNTRACK11=(
  prompts/instructions.md
  prompts/task-profiles.md
  scripts/cleanup-all-worktrees.sh
  scripts/cleanup-worktrees.sh
  scripts/escalation_causes.sh
  scripts/escalation_router.sh
  scripts/find_issue.sh
  scripts/opencode_gh.sh
  scripts/prepare.sh
  scripts/worktree-create.sh
  scripts/worktree-guard.sh
)
ALLOWLIST=(backend/uploads_prerelease docs/topics/iam/iam.md)

# D3 fail-closed precondition: the 12 entries removed by this Issue (11 untracked
# prepare links + the deleted multitodo.py). They must have been symlinks
# (mode 120000) immediately BEFORE the removal commit, otherwise `git rm
# --cached` would have taken real file content out of the index.
REMOVED12=("${UNTRACK11[@]}" scripts/multitodo.py)

precondition_symlinks() { # D3: fail closed (no artifact may stay PASS)
  local ref path mode
  ref="${VERIFY_PRECONDITION_REF:-}"
  if [ -z "$ref" ]; then
    ref="${ref:-$FIX_FIRST_PIN}"
    if [ -n "$ref" ]; then
      ref="${ref}^"
    else
      ref="HEAD"
    fi
  fi
  for path in "${REMOVED12[@]}"; do
    mode="$(git ls-tree "$ref" -- "$path" 2>/dev/null | awk '{print $1}')"
    if [ "$mode" != "120000" ]; then
      printf 'PRECONDITION_NOT_SYMLINK:%s (ref=%s mode=%s)\n' "$path" "$ref" "${mode:-absent}"
      return 1
    fi
  done
  return 0
}

artifact_path() {
  case "$1" in
    r1) printf '%s/R1-fresh-clone-prepare.txt\n' "$OUT_DIR" ;;
    r2) printf '%s/R2-fresh-clone-pristine.txt\n' "$OUT_DIR" ;;
    r3) printf '%s/R3-worktree-status.txt\n' "$OUT_DIR" ;;
    r4) printf '%s/R4-readd-resistance.txt\n' "$OUT_DIR" ;;
    r5) printf '%s/R5-symlink-drift.txt\n' "$OUT_DIR" ;;
    r6) printf '%s/R6-multitodo-removed.txt\n' "$OUT_DIR" ;;
    r7) printf '%s/R7-docs.txt\n' "$OUT_DIR" ;;
  esac
}
ART="$(artifact_path "$MODE")"

# D3 guard runs for every subcommand: a non-symlink pre-removal entry means the
# `git rm --cached` step could have destroyed real content, so fail closed.
if ! precondition_symlinks; then
  {
    verify_lib_provenance "$ISSUE"
    printf 'PRECONDITION=FAIL\n'
    verify_lib_result fail
  } > "$ART"
  exit 1
fi

finish_artifact() { # append reconciliation + RESULT line
  local out rc
  out="$(verify_lib_finish "$ISSUE" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >> "$ART"
  return "$rc"
}

force_fail() { # rewrite the trailing RESULT line
  sed -i '$ s/^RESULT: .*/RESULT: FAIL/' "$ART" 2>/dev/null || true
  return 1
}

clone_fresh() {
  rm -rf "$CLONE"
  git clone --quiet --no-hardlinks . "$CLONE" || {
    echo "ERROR: git clone failed" >&2; return 2
  }
  [ -r "$CLONE/.git" ] || [ -d "$CLONE/.git" ] || { echo "ERROR: clone missing .git" >&2; return 2; }
}

prepare_in_clone() {
  [ -r "$GLOBAL_REPO/scripts/prepare.sh" ] || {
    echo "ERROR: $GLOBAL_REPO/scripts/prepare.sh not readable" >&2; return 2
  }
  ( cd "$CLONE" && bash "$GLOBAL_REPO/scripts/prepare.sh" >/dev/null 2>&1 )
}

status_count() { # <clone-or-repo> <pattern> <paths...>
  local dir=$1 pat=$2; shift 2
  git -C "$dir" status --porcelain -- "$@" 2>/dev/null | grep -cE "$pat" || true
}

case "$MODE" in
  r1)
    clone_fresh || exit 2
    global_before="$(git -C "$GLOBAL_REPO" status --porcelain 2>/dev/null | sort | sha256sum | awk '{print $1}')"
    prepare_in_clone >/dev/null 2>&1
    prep_rc=$?
    global_after="$(git -C "$GLOBAL_REPO" status --porcelain 2>/dev/null | sort | sha256sum | awk '{print $1}')"
    ok=0; bad=0
    for p in "${UNTRACK11[@]}"; do
      if [ -L "$CLONE/$p" ]; then
        target="$(readlink "$CLONE/$p")"
        case "$target" in
          "$HOME"/.config/opencode/*) ok=$((ok+1)) ;;
          *) bad=$((bad+1)); printf 'BAD_TARGET:%s -> %s\n' "$p" "$target" ;;
        esac
      else
        bad=$((bad+1)); printf 'BAD_LINK:%s (not a symlink)\n' "$p"
      fi
    done
    modified="$(status_count "$CLONE" '^[[:space:]]?M' "${UNTRACK11[@]}")"
    untracked="$(status_count "$CLONE" '^\?\?' "${UNTRACK11[@]}")"
    guard=0
    [ "$global_before" = "$global_after" ] || guard=1
    {
      verify_lib_provenance "$ISSUE"
      printf 'PREPARE_RC=%s\n' "${prep_rc:-0}"
      printf 'GLOBAL_STATUS_DELTA=%s\n' "$guard"
      verify_lib_emit "CLONE_LINKS_OK=$ok"
      verify_lib_emit "CLONE_LINKS_BAD=$bad"
      verify_lib_emit "CLONE_TARGET_MODIFIED=$modified"
      verify_lib_emit "CLONE_TARGET_UNTRACKED=$untracked"
    } > "$ART"
    finish_artifact; rc=$?
    [ "$guard" = "0" ] || { force_fail; rc=1; }
    [ "${prep_rc:-0}" = "0" ] || rc=1
    exit "$rc"
    ;;

  r2)
    clone_fresh || exit 2
    lines="$(git -C "$CLONE" status --porcelain 2>/dev/null | grep -c . || true)"
    if [ -e "$CLONE/scripts/find_issue.sh" ] || [ -L "$CLONE/scripts/find_issue.sh" ]; then
      missing=0
    else
      missing=1
    fi
    indexed="$(git -C "$CLONE" ls-files -- "${UNTRACK11[@]}" 2>/dev/null | grep -c . || true)"
    {
      verify_lib_provenance "$ISSUE"
      verify_lib_emit "CLONE2_STATUS_LINES=$lines"
      verify_lib_emit "CLONE2_MISSING_SCRIPT=$missing"
      verify_lib_emit "CLONE2_INDEXED_PATHS=$indexed"
    } > "$ART"
    finish_artifact
    exit $?
    ;;

  r3)
    modified="$(status_count "$REPO_ROOT" '^[[:space:]]?M' "${TARGETS[@]}")"
    untracked="$(status_count "$REPO_ROOT" '^\?\?' "${TARGETS[@]}")"
    mapfile -t tracked < <(git ls-tree -r HEAD | awk '$1=="120000"{print $4}' | sort)
    tracked_n=${#tracked[@]}
    match=0
    want="$(printf '%s\n' "${ALLOWLIST[@]}" | sort)"
    got="$(printf '%s\n' "${tracked[@]}" | sort)"
    [ "$want" = "$got" ] && match=1
    {
      verify_lib_provenance "$ISSUE"
      printf 'TRACKED_SYMLINKS_LIST=%s\n' "$(printf '%s' "${tracked[*]:-none}")"
      verify_lib_emit "WT_MODIFIED_TARGETS=$modified"
      verify_lib_emit "WT_UNTRACKED_TARGETS=$untracked"
      verify_lib_emit "WT_TRACKED_SYMLINKS=$tracked_n"
      verify_lib_emit "WT_ALLOWLIST_MATCH=$match"
    } > "$ART"
    finish_artifact
    exit $?
    ;;

  r4)
    clone_fresh || exit 2
    prepare_in_clone >/dev/null 2>&1 || { echo "ERROR: prepare in clone failed" >&2; exit 2; }
    add_out="$(git -C "$CLONE" add -A -n 2>&1 || true)"
    listed=0
    for p in "${TARGETS[@]}"; do
      printf '%s\n' "$add_out" | grep -qF "'$p'" && listed=$((listed+1))
    done
    explicit_fails=0
    for p in scripts/find_issue.sh prompts/instructions.md start.sh; do
      if git -C "$CLONE" add -- "$p" >/dev/null 2>&1; then :; else explicit_fails=$((explicit_fails+1)); fi
    done
    git -C "$CLONE" reset -q >/dev/null 2>&1 || true
    ignore_hits=0
    for p in "${TARGETS[@]}"; do
      git -C "$CLONE" check-ignore -q -- "$p" && ignore_hits=$((ignore_hits+1))
    done
    {
      verify_lib_provenance "$ISSUE"
      verify_lib_emit "READD_ALL_LISTED=$listed"
      verify_lib_emit "READD_EXPLICIT_FAILS=$explicit_fails"
      verify_lib_emit "IGNORE_HITS=$ignore_hits"
    } > "$ART"
    finish_artifact
    exit $?
    ;;

  r5)
    LINKS="$REPO_ROOT/tmp/r5-links-3195.txt"
    TRACKED="$REPO_ROOT/tmp/r5-tracked-3195.txt"
    IGNORED="$REPO_ROOT/tmp/r5-ignored-3195.txt"
    UNIGN="$REPO_ROOT/tmp/r5-unignored-3195.txt"
    scan() { # write sorted link list
      find . \( -path ./.git -o -path ./tmp \) -prune -o -type l -print \
        | sed 's|^\./||' | sort > "$LINKS"
    }
    classify() {
      git ls-tree -r HEAD | awk '$1=="120000"{print $4}' | sort > "$TRACKED"
      git check-ignore --stdin < "$LINKS" 2>/dev/null | sort -u > "$IGNORED" || : > "$IGNORED"
      comm -23 "$LINKS" "$TRACKED" > "$REPO_ROOT/tmp/r5-cand-3195.txt"
      comm -23 "$REPO_ROOT/tmp/r5-cand-3195.txt" "$IGNORED" > "$UNIGN"
      tracked_n="$(comm -12 "$LINKS" "$TRACKED" | grep -c . || true)"
      unign_n="$(grep -c . "$UNIGN" || true)"
    }
    scan; classify
    drift_tracked=$tracked_n
    drift_unignored=$unign_n

    PROBE="scripts/zz-drift-probe-3195.sh"
    cleanup_probe() { rm -f "$REPO_ROOT/$PROBE"; }
    trap cleanup_probe EXIT INT TERM
    ln -s /tmp/does-not-exist-3195 "$REPO_ROOT/$PROBE"
    scan; classify
    neg_detect=0
    [ "$unign_n" -gt "$drift_unignored" ] && neg_detect=1
    cleanup_probe
    trap - EXIT INT TERM
    probe_left=0
    [ -e "$REPO_ROOT/$PROBE" ] || [ -L "$REPO_ROOT/$PROBE" ] && probe_left=1

    {
      verify_lib_provenance "$ISSUE"
      printf 'PROBE_LEFT=%s\n' "$probe_left"
      verify_lib_emit "DRIFT_UNIGNORED=$drift_unignored"
      verify_lib_emit "DRIFT_TRACKED=$drift_tracked"
      verify_lib_emit "DRIFT_NEG_DETECT=$neg_detect"
    } > "$ART"
    finish_artifact; rc=$?
    [ "$probe_left" = "0" ] || rc=1
    exit "$rc"
    ;;

  r6)
    tracked_n="$(git ls-files -- scripts/multitodo.py 2>/dev/null | grep -c . || true)"
    ref_hits="$(git grep -n -i 'multitodo' -- ':!docs/evidence' ':!tmp' ':!scripts/verify-3195.sh' 2>/dev/null | grep -c . || true)"
    prep_hits="$(git -C "$GLOBAL_REPO" show HEAD:scripts/prepare.sh 2>/dev/null | grep -c -i 'multitodo' || true)"
    FIXTURE="$REPO_ROOT/tmp/multitodo-fixture-3195.txt"
    printf 'reference: scripts/multitodo.py\n' > "$FIXTURE"
    neg_detect="$(grep -c -i 'multitodo' "$FIXTURE" || true)"
    [ "$neg_detect" -gt 0 ] && neg_detect=1
    {
      verify_lib_provenance "$ISSUE"
      printf 'FIXTURE=%s\n' "tmp/multitodo-fixture-3195.txt"
      verify_lib_emit "MULTITODO_TRACKED=$tracked_n"
      verify_lib_emit "MULTITODO_REF_HITS=$ref_hits"
      verify_lib_emit "MULTITODO_PREPARE_HITS=$prep_hits"
      verify_lib_emit "MULTITODO_NEG_DETECT=$neg_detect"
    } > "$ART"
    finish_artifact
    exit $?
    ;;

  r7)
    first=0; global_path=0; agents_rule=0
    grep -qF '环境初始化（新克隆第一步）' README.md && first=1
    grep -qF '~/.config/opencode/scripts/prepare.sh' README.md && global_path=1
    grep -qF 'prepare.sh` 生成的软链属本机运行时状态' AGENTS.md && agents_rule=1

    PATTERN='(^|[^[:alnum:]/])(bash|sh|source)[[:space:]]+(\./)?scripts/prepare\.sh'
    mapfile -t DOCS < <(git ls-files '*.md' | grep -v '^docs/evidence/' | sort)
    hits=0
    hit_lines="$(grep -nE "$PATTERN" "${DOCS[@]}" 2>/dev/null || true)"
    [ -n "$hit_lines" ] && hits="$(printf '%s\n' "$hit_lines" | grep -c . || true)"

    selftest=0
    if printf 'bash scripts/prepare.sh\n' | grep -qE "$PATTERN"; then selftest=1; fi

    {
      verify_lib_provenance "$ISSUE"
      printf 'DOCS_SCANNED=%s\n' "${#DOCS[@]}"
      [ -n "$hit_lines" ] && printf 'BOOTSTRAP_HIT_LINES=%s\n' "$(printf '%s' "$hit_lines" | tr '\n' '|')"
      verify_lib_emit "DOC_README_PREPARE_FIRST=$first"
      verify_lib_emit "DOC_README_GLOBAL_PATH=$global_path"
      verify_lib_emit "DOC_AGENTS_RUNTIME_LINK_RULE=$agents_rule"
      verify_lib_emit "DOC_RELATIVE_BOOTSTRAP_HITS=$hits"
      verify_lib_emit "DOC_PATTERN_SELFTEST=$selftest"
    } > "$ART"
    finish_artifact
    exit $?
    ;;
esac
