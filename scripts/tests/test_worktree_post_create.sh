#!/usr/bin/env bash
# #3024 evidence/regression runner: repo-local worktree post-create hook.
#
# Usage:
#   bash scripts/tests/test_worktree_post_create.sh r1   # 8 fixture cases through the real worktree-create.sh
#   bash scripts/tests/test_worktree_post_create.sh r2   # static portability + wiring + doc contract + safe exits
#   bash scripts/tests/test_worktree_post_create.sh r3   # scope guard (changed files / tracked deps / clean tree)
#
# Every row prints machine-readable tokens; any failed assertion prints the
# expected/actual pair and the row exits non-zero.
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3024
HOOK="scripts/worktree-post-create.sh"
DEPS_LIST="scripts/worktree-deps.txt"
DOC="docs/ops/worktree-deps.md"
CREATE="scripts/worktree-create.sh"
ROW="${1:-}"

# ---------------------------------------------------------------- provenance
HEAD_SHA="$(git rev-parse HEAD)"
FIX_REF="${FIX_COMMIT:-$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)}"
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}" 2>/dev/null || git rev-parse HEAD)"
if ! git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null; then
  echo "FATAL: FIX_COMMIT is not an ancestor of HEAD" >&2
  exit 3
fi
FIX_SHORT="$(git rev-parse --short=8 "$FIX_SHA")"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp')" ]; then
  DIRTY=true
fi
echo "# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
echo "GENERATED_AT_HEAD=$HEAD_SHA"

# ------------------------------------------------------------------- helpers
TMP="$(mktemp -d "$REPO/tmp/postcreate-$ISSUE.XXXXXX")" || exit 2
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

FAILED=0
CASES=0
CASE_FAILS=0

expect() { # name expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '%s=%s\n' "$name" "$actual"
  else
    printf '%s=MISMATCH(expected=%s actual=%s)\n' "$name" "$expected" "$actual"
    FAILED=1
  fi
}

finish() {
  echo "TEST_EXIT=$([ "$FAILED" = "0" ] && echo 0 || echo 1)"
  if [ "$FAILED" = "0" ]; then
    echo "RESULT: PASS"
    exit 0
  fi
  echo "RESULT: FAIL"
  exit 1
}

link_count() { # output-file
  grep -c '^LINKED:DEPS:' "$1" 2>/dev/null || true
}

has_token() { # output-file token
  grep -Fq -- "$2" "$1" 2>/dev/null
}

status_empty() { # worktree
  if [ -z "$(git -C "$1" status --porcelain --untracked-files=all 2>/dev/null)" ]; then
    echo 1
  else
    echo 0
  fi
}

linked_ok() { # worktree rel -> 1/0
  if [ -L "$1/$2" ] && [ -d "$1/$2" ]; then echo 1; else echo 0; fi
}

fixture_init() { # dir with_ignore tracked_worktree_deps
  local dir="$1" with_ignore="$2" tracked="$3"
  mkdir -p "$dir/frontend-mobile" "$dir/frontend-pc" "$dir/scripts" || return 1
  printf '{"name":"fixture-mobile"}\n' > "$dir/frontend-mobile/package.json"
  printf '{"name":"fixture-pc"}\n' > "$dir/frontend-pc/package.json"
  cp "$REPO/$HOOK" "$dir/scripts/worktree-post-create.sh" || return 1
  cp "$REPO/$DEPS_LIST" "$dir/scripts/worktree-deps.txt" || return 1
  if [ "$with_ignore" = "1" ]; then
    # Plain pattern (no trailing slash): it matches the symlink the hook creates.
    # A directory pattern would not match a symlink, which is why the hook then
    # refuses to link (see docs/ops/worktree-deps.md).
    printf 'node_modules\n' > "$dir/.gitignore"
  fi
  git -C "$dir" init -q >/dev/null 2>&1 || return 1
  git -C "$dir" symbolic-ref HEAD refs/heads/develop || return 1
  git -C "$dir" add -A >/dev/null 2>&1 || return 1
  if [ "$tracked" = "1" ]; then
    mkdir -p "$dir/frontend-mobile/node_modules" || return 1
    printf 'keep\n' > "$dir/frontend-mobile/node_modules/keep.txt"
    git -C "$dir" add -f frontend-mobile/node_modules/keep.txt >/dev/null 2>&1 || return 1
  fi
  git -C "$dir" -c user.name=fixture -c user.email=fixture@example.invalid \
    commit -q -m fixture >/dev/null 2>&1 || return 1
  return 0
}

fixture_main_deps() { # dir
  local dir="$1"
  mkdir -p "$dir/frontend-mobile/node_modules" "$dir/frontend-pc/node_modules"
  printf 'mobile\n' > "$dir/frontend-mobile/node_modules/.fixture-dep"
  printf 'pc\n' > "$dir/frontend-pc/node_modules/.fixture-dep"
}

create_worktree() { # fixture_dir project wt_root out_file [path_prefix]
  local dir="$1" project="$2" wt_root="$3" out="$4" prefix="${5:-}"
  local registry="$TMP/registry-$project.csv"
  {
    printf 'project,root\n'
    printf '%s,%s\n' "$project" "$dir"
  } > "$registry"
  (
    if [ -n "$prefix" ]; then
      PATH="$prefix:$PATH"
      export PATH
    fi
    OPENCODE_WORKTREE_ROOT="$wt_root" bash "$REPO/$CREATE" \
      --project "$project" --issue 9001 --base develop --no-fetch \
      --min-free-gb 0 --registry "$registry"
  ) > "$out" 2>&1
  printf '%s' "$?"
}

run_hook() { # repo_root worktree out_file
  OPENCODE_REPO_ROOT="$1" OPENCODE_WORKTREE_DIR="$2" bash "$1/scripts/worktree-post-create.sh" > "$3" 2>&1
  printf '%s' "$?"
}

case_start() {
  CASES=$((CASES + 1))
  CASE_FAIL_START=$FAILED
}

case_end() { # case-name
  if [ "$FAILED" = "$CASE_FAIL_START" ]; then
    expect "$1_RESULT" PASS PASS
  else
    expect "$1_RESULT" PASS FAIL
    CASE_FAILS=$((CASE_FAILS + 1))
  fi
}

case "$ROW" in
r1)
  # CASE 1 — single-level root, 2 packages, idempotent rerun, broken link repair
  C1_ROOT="$TMP/case1/repo"
  C1_WTROOT="$TMP/case1/wtroot"
  case_start
  if fixture_init "$C1_ROOT" 1 0 && fixture_main_deps "$C1_ROOT"; then
    C1_RC="$(create_worktree "$C1_ROOT" case1 "$C1_WTROOT" "$TMP/case1-create.out")"
    C1_WT="$C1_WTROOT/case1/wt-9001"
    expect CASE1_CREATE_RC 0 "$C1_RC"
    expect CASE1_LINK_COUNT 2 "$(link_count "$TMP/case1-create.out")"
    expect CASE1_MOBILE_LINK 1 "$(linked_ok "$C1_WT" frontend-mobile/node_modules)"
    expect CASE1_PC_LINK 1 "$(linked_ok "$C1_WT" frontend-pc/node_modules)"
    expect CASE1_STATUS_EMPTY 1 "$(status_empty "$C1_WT")"
    C1_RERUN_RC="$(run_hook "$C1_ROOT" "$C1_WT" "$TMP/case1-rerun.out")"
    expect CASE1_RERUN_RC 0 "$C1_RERUN_RC"
    if [ -s "$TMP/case1-rerun.out" ]; then
      expect CASE1_RERUN_SILENT 1 0
    else
      expect CASE1_RERUN_SILENT 1 1
    fi
    rm -f "$C1_WT/frontend-mobile/node_modules"
    ln -s "$TMP/case1/no-such-target" "$C1_WT/frontend-mobile/node_modules"
    run_hook "$C1_ROOT" "$C1_WT" "$TMP/case1-repair.out" >/dev/null
    if has_token "$TMP/case1-repair.out" "LINKED:DEPS:frontend-mobile/node_modules" &&
       [ "$(linked_ok "$C1_WT" frontend-mobile/node_modules)" = "1" ]; then
      expect CASE1_BROKEN_REPAIRED 1 1
    else
      expect CASE1_BROKEN_REPAIRED 1 0
    fi
  else
    expect CASE1_SETUP 1 0
  fi
  case_end CASE1

  # CASE 2 — deeper root layout (only injected paths may be used)
  C2_ROOT="$TMP/case2/layout-b/repo"
  C2_WTROOT="$TMP/case2/layout-b/wtroot"
  case_start
  if fixture_init "$C2_ROOT" 1 0 && fixture_main_deps "$C2_ROOT"; then
    C2_RC="$(create_worktree "$C2_ROOT" case2 "$C2_WTROOT" "$TMP/case2-create.out")"
    C2_WT="$C2_WTROOT/case2/wt-9001"
    expect CASE2_CREATE_RC 0 "$C2_RC"
    expect CASE2_LINK_COUNT 2 "$(link_count "$TMP/case2-create.out")"
    expect CASE2_MOBILE_LINK 1 "$(linked_ok "$C2_WT" frontend-mobile/node_modules)"
    expect CASE2_PC_LINK 1 "$(linked_ok "$C2_WT" frontend-pc/node_modules)"
    expect CASE2_STATUS_EMPTY 1 "$(status_empty "$C2_WT")"
  else
    expect CASE2_SETUP 1 0
  fi
  case_end CASE2

  # CASE 3 — root path and worktree root both contain spaces
  C3_ROOT="$TMP/my projects/tuneloop"
  C3_WTROOT="$TMP/path with space/wtroot"
  case_start
  if fixture_init "$C3_ROOT" 1 0 && fixture_main_deps "$C3_ROOT"; then
    C3_RC="$(create_worktree "$C3_ROOT" case3 "$C3_WTROOT" "$TMP/case3-create.out")"
    C3_WT="$C3_WTROOT/case3/wt-9001"
    expect CASE3_CREATE_RC 0 "$C3_RC"
    expect CASE3_LINK_COUNT 2 "$(link_count "$TMP/case3-create.out")"
    expect CASE3_MOBILE_LINK 1 "$(linked_ok "$C3_WT" frontend-mobile/node_modules)"
    expect CASE3_PC_LINK 1 "$(linked_ok "$C3_WT" frontend-pc/node_modules)"
    expect CASE3_STATUS_EMPTY 1 "$(status_empty "$C3_WT")"
  else
    expect CASE3_SETUP 1 0
  fi
  case_end CASE3

  # CASE 4 — ln fails (stub): WARN only, worktree creation still succeeds
  C4_ROOT="$TMP/case4/repo"
  C4_WTROOT="$TMP/case4/wtroot"
  C4_BIN="$TMP/case4/bin"
  case_start
  if fixture_init "$C4_ROOT" 1 0 && fixture_main_deps "$C4_ROOT"; then
    mkdir -p "$C4_BIN"
    printf '#!/bin/sh\nexit 1\n' > "$C4_BIN/ln"
    chmod +x "$C4_BIN/ln"
    C4_RC="$(create_worktree "$C4_ROOT" case4 "$C4_WTROOT" "$TMP/case4-create.out" "$C4_BIN")"
    C4_WT="$C4_WTROOT/case4/wt-9001"
    expect CASE4_CREATE_RC 0 "$C4_RC"
    expect CASE4_WARN_LINK_FAILED 1 "$([ "$(grep -c '^WARN:DEPS_LINK_FAILED:' "$TMP/case4-create.out" 2>/dev/null || true)" -ge 1 ] && echo 1 || echo 0)"
    expect CASE4_CREATED 1 "$([ -d "$C4_WT" ] && has_token "$TMP/case4-create.out" "CREATED:$C4_WT" && echo 1 || echo 0)"
    expect CASE4_LINK_COUNT 0 "$(link_count "$TMP/case4-create.out")"
  else
    expect CASE4_SETUP 1 0
  fi
  case_end CASE4

  # CASE 5 — main tree has no dependency directory: HINT, no link
  C5_ROOT="$TMP/case5/repo"
  C5_WTROOT="$TMP/case5/wtroot"
  case_start
  if fixture_init "$C5_ROOT" 1 0; then
    C5_RC="$(create_worktree "$C5_ROOT" case5 "$C5_WTROOT" "$TMP/case5-create.out")"
    C5_WT="$C5_WTROOT/case5/wt-9001"
    expect CASE5_CREATE_RC 0 "$C5_RC"
    expect CASE5_HINT_MISSING 1 "$([ "$(grep -c '^HINT:MAIN_TREE_DEPS_MISSING:' "$TMP/case5-create.out" 2>/dev/null || true)" -ge 1 ] && echo 1 || echo 0)"
    expect CASE5_LINK_COUNT 0 "$(link_count "$TMP/case5-create.out")"
    expect CASE5_NO_TARGET 1 "$([ ! -e "$C5_WT/frontend-mobile/node_modules" ] && [ ! -L "$C5_WT/frontend-mobile/node_modules" ] && echo 1 || echo 0)"
  else
    expect CASE5_SETUP 1 0
  fi
  case_end CASE5

  # CASE 6 — worktree already has a real dependency directory (tracked): SKIP, keep it
  C6_ROOT="$TMP/case6/repo"
  C6_WTROOT="$TMP/case6/wtroot"
  case_start
  if fixture_init "$C6_ROOT" 1 1 && fixture_main_deps "$C6_ROOT"; then
    C6_RC="$(create_worktree "$C6_ROOT" case6 "$C6_WTROOT" "$TMP/case6-create.out")"
    C6_WT="$C6_WTROOT/case6/wt-9001"
    expect CASE6_CREATE_RC 0 "$C6_RC"
    expect CASE6_SKIP_EXISTS 1 "$(has_token "$TMP/case6-create.out" "SKIP:DEPS_EXISTS:frontend-mobile/node_modules" && echo 1 || echo 0)"
    expect CASE6_LINK_COUNT 1 "$(link_count "$TMP/case6-create.out")"
    expect CASE6_PRESERVED 1 "$([ ! -L "$C6_WT/frontend-mobile/node_modules" ] && [ -f "$C6_WT/frontend-mobile/node_modules/keep.txt" ] && echo 1 || echo 0)"
    expect CASE6_PC_LINK 1 "$(linked_ok "$C6_WT" frontend-pc/node_modules)"
  else
    expect CASE6_SETUP 1 0
  fi
  case_end CASE6

  # CASE 7 — dependency path is not gitignored: WARN, no link, clean worktree
  C7_ROOT="$TMP/case7/repo"
  C7_WTROOT="$TMP/case7/wtroot"
  case_start
  if fixture_init "$C7_ROOT" 0 0 && fixture_main_deps "$C7_ROOT"; then
    C7_RC="$(create_worktree "$C7_ROOT" case7 "$C7_WTROOT" "$TMP/case7-create.out")"
    C7_WT="$C7_WTROOT/case7/wt-9001"
    expect CASE7_CREATE_RC 0 "$C7_RC"
    expect CASE7_WARN_NOT_IGNORED 1 "$([ "$(grep -c '^WARN:DEPS_NOT_IGNORED:' "$TMP/case7-create.out" 2>/dev/null || true)" -ge 1 ] && echo 1 || echo 0)"
    expect CASE7_LINK_COUNT 0 "$(link_count "$TMP/case7-create.out")"
    expect CASE7_STATUS_EMPTY 1 "$(status_empty "$C7_WT")"
  else
    expect CASE7_SETUP 1 0
  fi
  case_end CASE7

  # CASE 8 — this repository's REAL ignore rules (non-directory patterns):
  # both packages link and the worktree stays clean (#3024 Rev 2)
  C8_ROOT="$TMP/case8/repo"
  C8_WTROOT="$TMP/case8/wtroot"
  case_start
  if fixture_init "$C8_ROOT" 1 0 && fixture_main_deps "$C8_ROOT"; then
    # 用本仓真实 .gitignore（fix 后的非目录型版本）覆盖 fixture 的合成规则
    cp "$REPO/.gitignore" "$C8_ROOT/.gitignore" || expect CASE8_COPY_GITIGNORE 1 0
    git -C "$C8_ROOT" -c user.name=fixture -c user.email=fixture@example.invalid \
      commit -q -am 'real gitignore' >/dev/null 2>&1
    C8_DIRTYPE="$(grep -vE '^[[:space:]]*#' "$C8_ROOT/.gitignore" 2>/dev/null | grep -cE '(^|/)node_modules/$' 2>/dev/null || true)"
    [ -n "$C8_DIRTYPE" ] || C8_DIRTYPE=0
    if [ "$C8_DIRTYPE" = "0" ] && grep -qx 'node_modules' "$C8_ROOT/.gitignore" \
       && grep -qx 'frontend-pc/node_modules' "$C8_ROOT/.gitignore"; then
      expect CASE8_REAL_RULES 1 1
    else
      expect CASE8_REAL_RULES 1 0
    fi
    C8_RC="$(create_worktree "$C8_ROOT" case8 "$C8_WTROOT" "$TMP/case8-create.out")"
    C8_WT="$C8_WTROOT/case8/wt-9001"
    expect CASE8_CREATE_RC 0 "$C8_RC"
    expect CASE8_WARN_NOT_IGNORED 0 "$([ "$(grep -c '^WARN:DEPS_NOT_IGNORED:' "$TMP/case8-create.out" 2>/dev/null || true)" -ge 1 ] && echo 1 || echo 0)"
    expect CASE8_LINK_COUNT 2 "$(link_count "$TMP/case8-create.out")"
    expect CASE8_MOBILE_LINK 1 "$(linked_ok "$C8_WT" frontend-mobile/node_modules)"
    expect CASE8_PC_LINK 1 "$(linked_ok "$C8_WT" frontend-pc/node_modules)"
    expect CASE8_STATUS_EMPTY 1 "$(status_empty "$C8_WT")"
  else
    expect CASE8_SETUP 1 0
  fi
  case_end CASE8

  expect R1_CASES 8 "$CASES"
  expect R1_FAIL 0 "$CASE_FAILS"
  if [ "$FAILED" = "0" ]; then
    expect R1_OK 1 1
  else
    expect R1_OK 1 0
  fi
  finish
  ;;

r2)
  expect HOOK_IS_REGULAR_FILE 1 "$([ -f "$HOOK" ] && echo 1 || echo 0)"
  expect HOOK_IS_NOT_SYMLINK 1 "$([ ! -L "$HOOK" ] && echo 1 || echo 0)"
  expect HOOK_EXECUTABLE 1 "$([ -x "$HOOK" ] && echo 1 || echo 0)"

  BASH4_HITS="$(grep -E -c 'mapfile|declare -A|readlink -f|realpath -m|-maxdepth|stat -c|grep -P|sed -i|xargs -r|date -d' "$HOOK" 2>/dev/null || true)"
  [ -n "$BASH4_HITS" ] || BASH4_HITS=0
  expect HOOK_BASH4_TOKENS 0 "$BASH4_HITS"

  ABS_HITS="$(grep -E -c '\$HOME|~|/home/|/tmp|/opt/' "$HOOK" 2>/dev/null || true)"
  [ -n "$ABS_HITS" ] || ABS_HITS=0
  expect HOOK_ABS_PATH_TOKENS 0 "$ABS_HITS"

  LIST_ENTRIES="$(grep -Ev '^[[:space:]]*($|#)' "$DEPS_LIST" 2>/dev/null | wc -l | tr -d ' ')"
  expect DEPS_LIST_ENTRIES 1 "$LIST_ENTRIES"
  expect DEPS_LIST_HAS_NODE_MODULES 1 "$(grep -Fxq 'node_modules' "$DEPS_LIST" && echo 1 || echo 0)"

  expect WIRING_POST_CREATE_PATH 1 "$(grep -c 'POST_CREATE="\$ROOT/scripts/worktree-post-create.sh"' "$CREATE" 2>/dev/null || true)"
  expect WIRING_ENV_REPO_ROOT 1 "$(grep -c 'OPENCODE_REPO_ROOT=' "$CREATE" 2>/dev/null || true)"
  expect WIRING_ENV_WORKTREE_DIR 1 "$(grep -c 'OPENCODE_WORKTREE_DIR=' "$CREATE" 2>/dev/null || true)"

  # Missing injected variables must never fail.
  env -u OPENCODE_REPO_ROOT -u OPENCODE_WORKTREE_DIR bash "$HOOK" > "$TMP/r2-no-env.out" 2>&1
  NO_ENV_RC=$?
  if [ "$NO_ENV_RC" = "0" ] && has_token "$TMP/r2-no-env.out" 'WARN:POST_CREATE_ENV:'; then
    expect NO_ENV_SAFE 1 1
  else
    expect NO_ENV_SAFE 1 0
  fi

  # Missing dependency list: WARN only.
  mkdir -p "$TMP/r2-list/scripts" "$TMP/r2-list/wt/frontend-mobile"
  cp "$HOOK" "$TMP/r2-list/scripts/worktree-post-create.sh"
  printf '{}\n' > "$TMP/r2-list/wt/frontend-mobile/package.json"
  OPENCODE_REPO_ROOT="$TMP/r2-list" OPENCODE_WORKTREE_DIR="$TMP/r2-list/wt" \
    bash "$TMP/r2-list/scripts/worktree-post-create.sh" > "$TMP/r2-list.out" 2>&1
  LIST_RC=$?
  if [ "$LIST_RC" = "0" ] && has_token "$TMP/r2-list.out" 'WARN:DEPS_LIST_MISSING'; then
    expect MISSING_LIST_WARN 1 1
  else
    expect MISSING_LIST_WARN 1 0
  fi

  # Illegal dependency entry: WARN and no path created.
  mkdir -p "$TMP/r2-bad/scripts" "$TMP/r2-bad/wt/frontend-mobile" "$TMP/r2-bad/frontend-mobile/node_modules"
  cp "$HOOK" "$TMP/r2-bad/scripts/worktree-post-create.sh"
  printf '{}\n' > "$TMP/r2-bad/wt/frontend-mobile/package.json"
  {
    printf 'node_modules\n'
    printf '../escape\n'
  } > "$TMP/r2-bad/scripts/worktree-deps.txt"
  OPENCODE_REPO_ROOT="$TMP/r2-bad" OPENCODE_WORKTREE_DIR="$TMP/r2-bad/wt" \
    bash "$TMP/r2-bad/scripts/worktree-post-create.sh" > "$TMP/r2-bad.out" 2>&1
  BAD_RC=$?
  if [ "$BAD_RC" = "0" ] && has_token "$TMP/r2-bad.out" 'WARN:DEPS_BAD_ENTRY:../escape' \
     && [ ! -e "$TMP/r2-bad/escape" ] && [ ! -e "$TMP/wt/escape" ]; then
    expect DEPS_BAD_ENTRY_WARN 1 1
  else
    expect DEPS_BAD_ENTRY_WARN 1 0
  fi

  # 仓库 ignore 规则必须是非目录型：目录型既不匹配「尚不存在的路径」也不匹配软链
  GI_DIR="$(grep -vE '^[[:space:]]*#' .gitignore 2>/dev/null | grep -cE '(^|/)node_modules/$' 2>/dev/null || true)"
  [ -n "$GI_DIR" ] || GI_DIR=0
  GI_TOP="$(grep -cE '^node_modules$' .gitignore 2>/dev/null || true)"
  [ -n "$GI_TOP" ] || GI_TOP=0
  GI_PC="$(grep -cx 'frontend-pc/node_modules' .gitignore 2>/dev/null || true)"
  [ -n "$GI_PC" ] || GI_PC=0
  if [ "$GI_DIR" = "0" ] && [ "$GI_TOP" -ge 1 ] && [ "$GI_PC" = "1" ]; then
    expect GITIGNORE_NONDIR_OK 1 1
  else
    expect GITIGNORE_NONDIR_OK 1 0
  fi
  expect DOC_HAS_IGNORE_RULE_TYPES 1 "$(grep -Fq '## 目录型 vs 非目录型 ignore 规则' "$DOC" && echo 1 || echo 0)"
  expect DOC_HAS_NODE_SCOPE_LIMIT 1 "$(grep -Fq '只在 ignore 规则为「非目录型」的仓库上生效' "$DOC" && echo 1 || echo 0)"

  if [ -f "$DOC" ] && grep -Fq 'OPENCODE_REPO_ROOT' "$DOC" && grep -Fq 'OPENCODE_WORKTREE_DIR' "$DOC"; then
    expect DOC_HAS_ENV_CONTRACT 1 1
  else
    expect DOC_HAS_ENV_CONTRACT 1 0
  fi
  DOC_TOKENS="$(grep -c -E 'LINKED:DEPS:|SKIP:DEPS_EXISTS:|HINT:MAIN_TREE_DEPS_MISSING:|WARN:DEPS_NOT_IGNORED:|WARN:DEPS_LINK_FAILED:|WARN:DEPS_LIST_MISSING|WARN:DEPS_BAD_ENTRY:|WARN:POST_CREATE_ENV:' "$DOC" 2>/dev/null || true)"
  if [ -n "$DOC_TOKENS" ] && [ "$DOC_TOKENS" -ge 8 ]; then
    expect DOC_HAS_TOKEN_LIST 1 1
  else
    expect DOC_HAS_TOKEN_LIST 1 0
  fi
  expect DOC_HAS_NO_INSTALL_RULE 1 "$(grep -Fq '禁止在 worktree 内执行 `npm install`' "$DOC" && echo 1 || echo 0)"
  expect DOC_HAS_MANUAL_RERUN 1 "$(grep -Fq '手工补跑' "$DOC" && echo 1 || echo 0)"

  if [ "$FAILED" = "0" ]; then
    expect R2_OK 1 1
  else
    expect R2_OK 1 0
  fi
  finish
  ;;

r3)
  BASE_REF="origin/develop"
  git rev-parse --verify --quiet "$BASE_REF" >/dev/null 2>&1 || BASE_REF="develop"
  CHANGED="$(git diff --name-only "$BASE_REF"...HEAD 2>/dev/null || true)"
  [ -n "$CHANGED" ] || CHANGED="$(git diff --name-only "$BASE_REF"..HEAD 2>/dev/null || true)"
  printf '%s\n' "$CHANGED" | sed '/^$/d' > "$TMP/changed.txt"

  VIOLATIONS=0
  PRODUCT=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      "$HOOK"|"$DEPS_LIST"|scripts/tests/test_worktree_post_create.sh|"$DOC"|.gitignore) ;;
      docs/evidence/3024/*) ;;
      *) VIOLATIONS=$((VIOLATIONS + 1)) ;;
    esac
    case "$f" in
      backend/*|frontend-pc/*|frontend-mobile/*) PRODUCT=$((PRODUCT + 1)) ;;
    esac
  done < "$TMP/changed.txt"

  TRACKED_DEPS="$(git ls-files | grep -cE '(^|/)node_modules/' 2>/dev/null || true)"
  [ -n "$TRACKED_DEPS" ] || TRACKED_DEPS=0

  REAL_TREE="$(git status --porcelain --untracked-files=all 2>/dev/null | grep -Ev '^(..|\?\?) (docs/evidence/3024/|tmp/)' || true)"
  REAL_TREE_CLEAN=0
  [ -z "$REAL_TREE" ] && REAL_TREE_CLEAN=1

  expect SCOPE_VIOLATIONS 0 "$VIOLATIONS"
  expect SCOPE_PRODUCT_CODE 0 "$PRODUCT"
  expect SCOPE_TRACKED_NODE_MODULES 0 "$TRACKED_DEPS"
  expect SCOPE_REAL_TREE_CLEAN 1 "$REAL_TREE_CLEAN"

  if [ "$FAILED" = "0" ]; then
    expect R3_OK 1 1
  else
    expect R3_OK 1 0
  fi
  finish
  ;;

*)
  echo "usage: $0 <r1|r2|r3>" >&2
  exit 2
  ;;
esac
