#!/usr/bin/env bash
# Repo-local worktree post-create hook (#3024).
#
# The global scripts/worktree-create.sh runs this file right after
# `git worktree add`, when it exists, with two injected variables:
#
#   OPENCODE_REPO_ROOT     absolute path of the repository owning the worktree
#   OPENCODE_WORKTREE_DIR  absolute path of the freshly created worktree
#
# Purpose: a new worktree only contains tracked files, so heavy dependency
# directories (node_modules ...) are missing and every command that needs them
# has to download everything again. This hook links them from the main tree
# instead, using only the two injected paths and repo-relative entries from
# scripts/worktree-deps.txt.
#
# Every failure path prints WARN and exits 0 on purpose: preparing local state
# must never block or break worktree creation.
#
# Portability: bash 3.2 + POSIX find syntax only (macOS ships bash 3.2).
set -u

ROOT="${OPENCODE_REPO_ROOT:-}"
WT="${OPENCODE_WORKTREE_DIR:-}"

env_warn() {
  printf 'WARN:POST_CREATE_ENV:%s\n' "$1"
}

if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  env_warn OPENCODE_REPO_ROOT
  exit 0
fi
if [ -z "$WT" ] || [ ! -d "$WT" ]; then
  env_warn OPENCODE_WORKTREE_DIR
  exit 0
fi

DEPS_LIST="$ROOT/scripts/worktree-deps.txt"
if [ ! -f "$DEPS_LIST" ]; then
  printf 'WARN:DEPS_LIST_MISSING\n'
  exit 0
fi

# One dependency entry for one package directory.
# Decision order is fixed (see the Accepted Plan of #3024, D7):
#   main missing -> existing real dir -> valid link (silent) -> ignore gate -> link
link_entry() { # pkg_rel entry
  local pkg_rel="$1" entry="$2" rel main_path wt_path parent
  case "$entry" in
    /*)
      printf 'WARN:DEPS_BAD_ENTRY:%s\n' "$entry"
      return 0
      ;;
  esac
  case "$entry" in
    *..*)
      printf 'WARN:DEPS_BAD_ENTRY:%s\n' "$entry"
      return 0
      ;;
  esac
  case "$entry" in
    *[[:space:]]*)
      printf 'WARN:DEPS_BAD_ENTRY:%s\n' "$entry"
      return 0
      ;;
  esac
  if [ -n "$pkg_rel" ]; then
    rel="$pkg_rel/$entry"
  else
    rel="$entry"
  fi
  main_path="$ROOT/$rel"
  wt_path="$WT/$rel"

  if [ ! -d "$main_path" ]; then
    printf 'HINT:MAIN_TREE_DEPS_MISSING:%s\n' "$rel"
    return 0
  fi

  if [ -L "$wt_path" ]; then
    if [ -d "$wt_path" ]; then
      # Already a working link: idempotent, say nothing.
      return 0
    fi
    # Broken link: drop it and relink below.
    rm -f "$wt_path" 2>/dev/null || {
      printf 'WARN:DEPS_LINK_FAILED:%s\n' "$rel"
      return 0
    }
  elif [ -e "$wt_path" ]; then
    printf 'SKIP:DEPS_EXISTS:%s\n' "$rel"
    return 0
  fi

  # Never make the worktree dirty: only link paths the repo ignores.
  # The check is on the link path itself, fail-closed. Note that a gitignore
  # directory pattern ("frontend-pc/node_modules/") does not match the symlink
  # we are about to create (git treats a symlink as a file), so such a rule
  # yields WARN:DEPS_NOT_IGNORED instead of a dirty worktree.
  if ! git -C "$WT" check-ignore -q "$rel" 2>/dev/null; then
    printf 'WARN:DEPS_NOT_IGNORED:%s\n' "$rel"
    return 0
  fi

  parent="$WT/$pkg_rel"
  if [ -n "$pkg_rel" ] && [ ! -d "$parent" ]; then
    mkdir -p "$parent" 2>/dev/null || {
      printf 'WARN:DEPS_LINK_FAILED:%s\n' "$rel"
      return 0
    }
  fi

  if ln -s "$main_path" "$wt_path" 2>/dev/null; then
    printf 'LINKED:DEPS:%s\n' "$rel"
  else
    printf 'WARN:DEPS_LINK_FAILED:%s\n' "$rel"
  fi
  return 0
}

# `-prune` keeps the scan out of dependency directories (POSIX find only).
find "$WT" -name node_modules -prune -o -name package.json -print 2>/dev/null |
while IFS= read -r pkg_file; do
  [ -n "$pkg_file" ] || continue
  pkg_dir="${pkg_file%/package.json}"
  pkg_rel="${pkg_dir#"$WT"/}"
  if [ "$pkg_rel" = "$pkg_dir" ]; then
    pkg_rel=""
  fi
  while IFS= read -r entry || [ -n "$entry" ]; do
    entry="${entry%$'\r'}"
    case "$entry" in
      ''|'#'*) continue ;;
    esac
    link_entry "$pkg_rel" "$entry"
  done < "$DEPS_LIST"
done

exit 0
