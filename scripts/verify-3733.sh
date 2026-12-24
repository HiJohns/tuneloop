#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3733.sh — evidence runner for #3733
#   PC 会员手册/内容编辑共享富文本编辑器（图片插入修复 + 单一实现收敛）
#
# 用法：bash scripts/verify-3733.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
#   r1  docs/evidence/3733/R1-richtext-helper-unit.txt
#       node --test 共享纯函数单测（handler 忽略 toolbar value / 光标 / 失败提示 / 多实例）
#   r2  docs/evidence/3733/R2-handbook-dom.txt
#       esbuild + headless Chromium 真实 DOM：会员手册插图/保存/重载/失败 toast/保存不空白
#   r3  docs/evidence/3733/R3-content-tabs-dom.txt
#       esbuild + headless Chromium 真实 DOM：内容编辑多 tab 隔离/各自保存/失败 toast
#   r4  docs/evidence/3733/R4-single-source-guard.txt
#       node --test 静态单一实现守卫 + 负例注入
#   r5  docs/evidence/3733/R5-pc-lint-build.txt
#       ESLint(no-undef=0) + fresh npm run build
#   r6  docs/evidence/3733/R6-docs-static.txt
#       ui.md §3.34 口径 + 移动端 RichContent 入口静态断言
#   all 顺序生成 r1..r6 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3733/plan.md）。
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
    r1|r2|r3|r4|r5|r6) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6); shift ;;
    *)
      echo "usage: bash scripts/verify-3733.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3733.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3733
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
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

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-richtext-helper-unit.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-handbook-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-content-tabs-dom.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-single-source-guard.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-pc-lint-build.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs-static.txt" ;;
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

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r1-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/richTextEditor-3733.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r1 node_test_rc=$test_rc"
      emit R1_NODE_TEST_EXIT "$node_exit"
      expect R1_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 80 "$test_log" >&2 || true
      fi
      local tokens=(
        T3733_HANDLER_IGNORES_TOOLBAR_VALUE T3733_CURSOR_INSERT_AT_SELECTION
        T3733_CURSOR_FALLBACK_END T3733_UPLOAD_SUCCESS_NO_ERROR
        T3733_UPLOAD_FAIL_MESSAGE T3733_UPLOAD_FAIL_DEFAULT
        T3733_UPLOAD_THROW_DEFAULT T3733_EDITOR_MISSING_TOAST
        T3733_MULTI_INSTANCE_ISOLATED
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3733-ui.mjs" handbook ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r2 ui_rc=$ui_rc"
      emit R2_UI_EXIT "$ui_exit"
      expect R2_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 120 "$ui_log" >&2 || true
      fi
      local tokens=(
        UI3733_HANDBOOK_LOAD_RENDER UI3733_HANDBOOK_IMAGE_INSERTED
        UI3733_HANDBOOK_SAVE_PUT_HAS_IMAGE UI3733_HANDBOOK_RELOAD_RENDER_IMAGE
        UI3733_HANDBOOK_UPLOAD_FAIL_TOAST UI3733_HANDBOOK_SAVING_NO_BLANK
        UI3733_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r3-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3733-ui.mjs" content ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r3 ui_rc=$ui_rc"
      emit R3_UI_EXIT "$ui_exit"
      expect R3_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 120 "$ui_log" >&2 || true
      fi
      local tokens=(
        UI3733_CONTENT_TAB_A_IMAGE UI3733_CONTENT_TAB_B_CLEAN_BEFORE_INSERT
        UI3733_CONTENT_TAB_B_IMAGE UI3733_CONTENT_TAB_A_ISOLATED
        UI3733_CONTENT_SAVE_A_PUT_KEY UI3733_CONTENT_SAVE_B_PUT_KEY
        UI3733_CONTENT_UPLOAD_FAIL_TOAST UI3733_CONTENT_SAVE_NO_BLANK
        UI3733_CONTENT_NO_JS_ERRORS
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r4)
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r4-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/richTextEditorSingleSource-3733.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r4 node_test_rc=$test_rc"
      emit R4_NODE_TEST_EXIT "$node_exit"
      expect R4_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 80 "$test_log" >&2 || true
      fi
      local tokens=(
        T3733_SHARED_COMPONENT_EXISTS T3733_PAGES_USE_SHARED_COMPONENT
        T3733_PAGES_NO_DUPLICATE_HANDLER T3733_PAGES_NO_INLINE_MODULES
        T3733_NO_THIRD_COPY T3733_SIMPLE_EDITORS_AUDITED
        T3733_NEGATIVE_COPY_DETECTED T3733_NEGATIVE_INLINE_MODULES_DETECTED
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r5)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/utils/richTextEditor.js src/components/RichTextEditor.jsx src/pages/System/MembershipHandbookPage.jsx src/pages/admin/ContentEdit.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local no_undef
      no_undef="$(grep -o 'no-undef' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$no_undef" ] || no_undef=0
      info "r5 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit T3733_PC_ESLINT_EXIT "$eslint_exit"
      emit T3733_PC_ESLINT_UNDEF "$no_undef"
      expect T3733_PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect T3733_PC_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local build_log="$WORK/r5-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r5 build_rc=$build_rc"
      emit T3733_PC_BUILD_EXIT "$build_exit"
      expect T3733_PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R5_CMD_EXIT "$cmd_exit"
      expect R5_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r6)
      local ui_doc="docs/spec/ui/ui.md"
      local mobile="frontend-mobile/src/pages/MembershipCenter.jsx"
      local shared_component=0 handbook_reuse=0 content_reuse=0 no_duplicate=0 mobile_rich=0
      if grep -qF 'frontend-pc/src/components/RichTextEditor.jsx' "$ui_doc"; then shared_component=1; fi
      if grep -qF '`/system/membership-handbook` 会员手册编辑' "$ui_doc"; then handbook_reuse=1; fi
      if grep -qF '`/system/content-edit` 内容编辑' "$ui_doc"; then content_reuse=1; fi
      if grep -qF '禁止页面复制 `imageHandler`、内联 `modules`/toolbar 配置' "$ui_doc"; then no_duplicate=1; fi
      if grep -qF '<RichContent html={handbookHtml} />' "$mobile"; then mobile_rich=1; fi
      emit DOC3733_SHARED_COMPONENT "$shared_component"
      emit DOC3733_HANDBOOK_REUSE "$handbook_reuse"
      emit DOC3733_CONTENT_REUSE "$content_reuse"
      emit DOC3733_NO_DUPLICATE_RULE "$no_duplicate"
      emit DOC3733_MOBILE_RICHCONTENT "$mobile_rich"
      expect DOC3733_SHARED_COMPONENT "$shared_component" 1 || failed=1
      expect DOC3733_HANDBOOK_REUSE "$handbook_reuse" 1 || failed=1
      expect DOC3733_CONTENT_REUSE "$content_reuse" 1 || failed=1
      expect DOC3733_NO_DUPLICATE_RULE "$no_duplicate" 1 || failed=1
      expect DOC3733_MOBILE_RICHCONTENT "$mobile_rich" 1 || failed=1
      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R6_DOCS_EXIT "$cmd_exit"
      expect R6_DOCS_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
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
  for m in r1 r2 r3 r4 r5 r6; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6; do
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
