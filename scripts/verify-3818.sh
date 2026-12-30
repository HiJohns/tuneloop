#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3818.sh — evidence runner for #3818
#   PC rich text editor upload overlay coverage + input blocking
#
# 用法：bash scripts/verify-3818.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3818/R1-richtext-overlay-unit.txt
#       node --test 覆盖几何纯函数 + legacy 负例 + #3780/#3733 回归
#   r2  docs/evidence/3818/R2-richtext-overlay-dom.txt
#       esbuild + headless Chromium 真实 DOM：布局/覆盖/输入阻断/成功失败恢复/负例
#   r3  docs/evidence/3818/R3-pc-build.txt
#       PC ESLint + fresh PC build
#   all 顺序生成 r1..r3 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3818/plan.md）。
#   * 重命令（node/npm/eslint）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3); shift ;;
    *)
      echo "usage: bash scripts/verify-3818.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3818.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3818
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }
mkdir -p "$WORK/tmp"

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

# emit_check NAME actual expected — emit + compare, marking ROW_FAILED on mismatch.
emit_check() {
  emit "$1" "$2"
  if ! expect "$1" "$2" "$3"; then ROW_FAILED=1; fi
}

check_tokens() { # check_tokens <log> TOKEN=EXPECTED...
  local log="$1"
  shift
  local pair name expected v
  for pair in "$@"; do
    name="${pair%%=*}"
    expected="${pair#*=}"
    v="$(tok "$log" "$name")"
    emit_check "$name" "$v" "$expected"
  done
}

all_tokens_one() { # all_tokens_one <log> NAME...
  local log="$1"
  shift
  local name
  for name in "$@"; do
    [ "$(tok "$log" "$name")" = "1" ] || return 1
  done
  return 0
}

finish_exit_token() { # finish_exit_token R1_EXIT
  local name="$1"
  emit "$name" "$ROW_FAILED"
  [ "$ROW_FAILED" = "0" ] || info "CHECK:$name=MISMATCH actual=$ROW_FAILED expected=0"
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-richtext-overlay-unit.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-richtext-overlay-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-build.txt" ;;
  esac
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

run_row() {
  local row="$1"
  ROW_FAILED=0
  case "$row" in
    r1)
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r1.log" rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/richTextEditorOverlay-3818.test.mjs \
          tests/richTextEditor-3780.test.mjs \
          tests/richTextEditor-3733.test.mjs \
          tests/richTextEditorSingleSource-3733.test.mjs
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      info "r1 node_test_rc=$rc"
      [ "$rc" -eq 0 ] || ROW_FAILED=1
      [ "$rc" -eq 0 ] || tail -n 100 "$log.clean" >&2 || true
      check_tokens "$log.clean" \
        "RT3818_OVERLAY_COVERS_OVERFLOW_EDITOR=1" \
        "RT3818_OVERLAY_UNION_BOUNDS=1" \
        "RT3818_OVERLAY_NULL_FALLBACK=1" \
        "RT3818_NEGATIVE_CONTAINER_ONLY_GAP=1"
      local regression=0
      if [ "$rc" -eq 0 ] \
        && all_tokens_one "$log.clean" \
          T3733_CURSOR_INSERT_AT_SELECTION \
          T3733_SHARED_COMPONENT_EXISTS \
          T3733_NO_THIRD_COPY \
          RT3780_CURSOR_CAPTURED_AT_CLICK \
          RT3780_CURSOR_INSERT_AT_SAVED_RANGE \
          RT3780_SELECTION_RESTORED_AFTER_UPLOAD \
          RT3780_UPLOAD_STATE_START_END \
          RT3780_UPLOAD_STATE_RESET_ON_FAILURE \
          RT3780_DUPLICATE_UPLOAD_BLOCKED \
          RT3780_NEGATIVE_NO_CAPTURE_RED \
          RT3780_NEGATIVE_NO_GUARD_RED; then
        regression=1
      fi
      emit_check RT3818_3733_3780_REGRESSION "$regression" 1
      finish_exit_token R1_EXIT
      return "$ROW_FAILED"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r2.log" rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3818-ui.mjs" ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      info "r2 ui_rc=$rc"
      [ "$rc" -eq 0 ] || ROW_FAILED=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log.clean" >&2 || true
      fi
      check_tokens "$log.clean" \
        "UI3818_NO_WRAPPER_OVERFLOW=1" \
        "UI3818_OVERLAY_COVERS_FULL_EDITOR=1" \
        "UI3818_OVERLAY_COVERS_LAST_LINE=1" \
        "UI3818_MOUSE_BLOCKED_LAST_LINE=1" \
        "UI3818_KEYBOARD_BLOCKED_DURING_UPLOAD=1" \
        "UI3818_DUPLICATE_CLICK_BLOCKED=1" \
        "UI3818_OVERLAY_GONE_AFTER_UPLOAD=1" \
        "UI3818_EDITOR_RESTORED_AFTER_SUCCESS=1" \
        "UI3818_CURSOR_INSERT_PRESERVED=1" \
        "UI3818_EDITOR_RESTORED_AFTER_FAILURE=1" \
        "UI3818_NO_JS_ERRORS=1" \
        "UI3818_NEGATIVE_OLD_INSET_GAP_DETECTED=1"
      finish_exit_token R2_EXIT
      return "$ROW_FAILED"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r3-eslint.log" eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint \
          src/components/RichTextEditor.jsx \
          src/utils/richTextEditor.js \
          tests/richTextEditorOverlay-3818.test.mjs
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      strip_ansi "$eslint_log" > "$eslint_log.clean"
      local eslint_undef
      eslint_undef="$(grep -o 'no-undef' "$eslint_log.clean" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$eslint_undef" ] || eslint_undef=0
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 pc_eslint_rc=$eslint_rc no_undef=$eslint_undef"
      [ "$eslint_rc" -eq 0 ] || tail -n 60 "$eslint_log.clean" >&2 || true
      emit_check T3818_PC_ESLINT_EXIT "$eslint_exit" 0
      emit_check T3818_PC_ESLINT_UNDEF "$eslint_undef" 0

      local build_log="$WORK/r3-pc-build.log" build_rc=0
      (
        cd "$PC_DIR" || exit 2
        TMPDIR="$WORK/tmp" heavy npm run build
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r3 pc_build_rc=$build_rc"
      [ "$build_rc" -eq 0 ] || tail -n 80 "$build_log" >&2 || true
      emit_check T3818_PC_BUILD_EXIT "$build_exit" 0
      finish_exit_token R3_EXIT
      return "$ROW_FAILED"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
