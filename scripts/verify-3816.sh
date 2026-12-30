#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3816.sh — evidence runner for #3816
#   PC 商户管理：独立详情/创建/编辑视图 + 返回保留分页 + 深链加载
#
# 用法：bash scripts/verify-3816.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3816/R1-pc-detail-view.txt
#       headless Chromium 真实 DOM：列表第2页→详情独立视图（无表格）→返回保留分页→深链加载→
#       不存在「未找到该商户」→商户管理员默认所有人 Tab / 无创建按钮→无 JS 错误
#   r2  docs/evidence/3816/R2-pc-form-view.txt
#       headless Chromium 真实 DOM：创建独立视图→取消返回保留分页；详情→编辑独立视图→取消回详情
#   r3  docs/evidence/3816/R3-frontend-unit.txt
#       Node 22 node --test：merchantView 纯函数 + 页面接线守卫（含旧布局负例）+ 既有 5 个商户测试回归
#   r4  docs/evidence/3816/R4-docs.txt
#       docs/spec/ui/ui.md 信息架构静态断言
#   r5  docs/evidence/3816/R5-lint-build.txt
#       Node 22 ESLint（errorCount=0）+ vite build
#   all 顺序生成 r1..r5 并统一对账
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL；
# token 唯一源 = docs/evidence/3816/plan.md。重命令经 heavy-run.sh --scope host。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3816.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3816.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3816
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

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

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME"/.nvm/versions/node/v22.*/bin/node "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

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

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-pc-detail-view.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-pc-form-view.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-frontend-unit.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-lint-build.txt" ;;
  esac
}

run_ui_row() { # run_ui_row <r1|r2> <prefix> <token mapping pairs...>
  local row="$1" prefix="$2"; shift 2
  local ui_log="$WORK/$row-ui.log" ui_rc=0 failed=0
  ( cd "$REPO" || exit 2; heavy "$NODE" "$REPO/scripts/verify-3816-ui.mjs" "$row" ) > "$ui_log" 2>&1 || ui_rc=$?
  local ui_exit=0
  [ "$ui_rc" -eq 0 ] || ui_exit=1
  info "$row ui_rc=$ui_rc"
  emit "${prefix}_UI_EXIT" "$ui_exit"
  expect "${prefix}_UI_EXIT" "$ui_exit" 0 || failed=1
  if [ "$ui_rc" -ne 0 ]; then
    echo "# ui failure tail:" >&2
    tail -n 120 "$ui_log" >&2 || true
  fi
  local pair token src v
  for pair in "$@"; do
    token="${pair%%:*}"
    src="${pair##*:}"
    v="$(tok "$ui_log" "$src")"
    emit "$token" "$v"
    expect "$token" "$v" 1 || failed=1
  done
  return "$failed"
}

run_row() {
  local row="$1" failed=0
  case "$row" in
    r1)
      run_ui_row r1 R1 \
        "R1_LIST_TABLE_PRESENT:UI3816_R1_LIST_TABLE_PRESENT" \
        "R1_DETAIL_URL:UI3816_R1_DETAIL_URL" \
        "R1_DETAIL_NO_LIST_TABLE:UI3816_R1_DETAIL_NO_LIST_TABLE" \
        "R1_DETAIL_NAME_VISIBLE:UI3816_R1_DETAIL_NAME_VISIBLE" \
        "R1_BACK_RESTORES_PAGE:UI3816_R1_BACK_RESTORES_PAGE" \
        "R1_DEEP_LINK_FETCHED:UI3816_R1_DEEP_LINK_FETCHED" \
        "R1_NOT_FOUND_STATE:UI3816_R1_NOT_FOUND_STATE" \
        "R1_MA_DETAIL_MEMBERS_TAB:UI3816_R1_MA_DETAIL_MEMBERS_TAB" \
        "R1_MA_CREATE_HIDDEN:UI3816_R1_MA_CREATE_HIDDEN" \
        "R1_NO_JS_ERRORS:UI3816_R1_NO_JS_ERRORS" || failed=1
      return "$failed"
      ;;
    r2)
      run_ui_row r2 R2 \
        "R2_CREATE_URL:UI3816_R2_CREATE_URL" \
        "R2_CREATE_NO_LIST_TABLE:UI3816_R2_CREATE_NO_LIST_TABLE" \
        "R2_CREATE_FORM_VISIBLE:UI3816_R2_CREATE_FORM_VISIBLE" \
        "R2_CREATE_CANCEL_RESTORES_PAGE:UI3816_R2_CREATE_CANCEL_RESTORES_PAGE" \
        "R2_EDIT_URL:UI3816_R2_EDIT_URL" \
        "R2_EDIT_NO_LIST_TABLE:UI3816_R2_EDIT_NO_LIST_TABLE" \
        "R2_EDIT_FORM_VISIBLE:UI3816_R2_EDIT_FORM_VISIBLE" \
        "R2_EDIT_CANCEL_TO_DETAIL:UI3816_R2_EDIT_CANCEL_TO_DETAIL" \
        "R2_NO_JS_ERRORS:UI3816_R2_NO_JS_ERRORS" || failed=1
      return "$failed"
      ;;
    r3)
      local token_file="$WORK/r3-tokens.txt" test_log="$WORK/r3-node-test.log" test_rc=0
      : > "$token_file"
      ( cd "$PC_DIR" || exit 2
        VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test tests/merchantNavigation-3816.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r3 node_test_rc=$test_rc"
      emit R3_NODE_TEST_EXIT "$node_exit"
      expect R3_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 120 "$test_log" >&2 || true
      fi
      local token v
      for token in R3_VIEW_RESOLVE R3_LIST_QUERY_PRESERVE R3_WIRING_GUARDS R3_NEGATIVE_GUARD; do
        v="$(tok "$token_file" "$token")"
        if [ "$v" = "0" ] && grep -qE "^${token}=" "$test_log" 2>/dev/null; then
          v="$(tok "$test_log" "$token")"
        fi
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local reg_id reg_file reg_rc reg_exit
      for pair in 2841:merchantCreateSuccess-2841 3319:createOutcomeWiring-3319 3330:operationOutcomeWiring-3330 3636:merchantDeleteFailure-3636 3781:settlementWiring-3781; do
        reg_id="${pair%%:*}"
        reg_file="${pair##*:}"
        reg_rc=0
        ( cd "$PC_DIR" || exit 2
          heavy "$NODE" --test "tests/${reg_file}.test.mjs"
        ) > "$WORK/r3-reg-${reg_id}.log" 2>&1 || reg_rc=$?
        reg_exit=0
        [ "$reg_rc" -eq 0 ] || reg_exit=1
        info "r3 regression_${reg_id}_rc=$reg_rc"
        emit "R3_REGRESSION_${reg_id}_EXIT" "$reg_exit"
        expect "R3_REGRESSION_${reg_id}_EXIT" "$reg_exit" 0 || failed=1
      done
      return "$failed"
      ;;
    r4)
      local ui_doc="$REPO/docs/spec/ui/ui.md"
      local independent_view=0 routes=0 back_page=0 old_absent=0
      if grep -qF '#3816' "$ui_doc" \
         && grep -qF '独立详情视图' "$ui_doc" \
         && grep -qF '独立创建视图' "$ui_doc" \
         && grep -qF '不再将详情/创建表单置于列表表格下方' "$ui_doc"; then
        independent_view=1
      fi
      if grep -qF '/merchants/:id' "$ui_doc" \
         && grep -qF '/merchants/new' "$ui_doc" \
         && grep -qF '/merchants/:id?mode=edit' "$ui_doc" \
         && grep -qF 'GET /api/merchants/:id' "$ui_doc" \
         && grep -qF '未找到该商户' "$ui_doc"; then
        routes=1
      fi
      if grep -qF '返回列表' "$ui_doc" \
         && grep -qF '保留' "$ui_doc" \
         && grep -qF 'page' "$ui_doc" && grep -qF 'pageSize' "$ui_doc"; then
        back_page=1
      fi
      if ! grep -qF '请点击左侧商户查看详情' "$ui_doc" \
         && ! grep -qF '列表表格下方展示详情' "$ui_doc"; then
        old_absent=1
      fi
      emit R4_UI_INDEPENDENT_VIEW "$independent_view"
      emit R4_UI_ROUTES "$routes"
      emit R4_UI_BACK_PRESERVE_PAGE "$back_page"
      emit R4_UI_OLD_LAYOUT_ABSENT "$old_absent"
      expect R4_UI_INDEPENDENT_VIEW "$independent_view" 1 || failed=1
      expect R4_UI_ROUTES "$routes" 1 || failed=1
      expect R4_UI_BACK_PRESERVE_PAGE "$back_page" 1 || failed=1
      expect R4_UI_OLD_LAYOUT_ABSENT "$old_absent" 1 || failed=1
      local doc_exit=0
      [ "$failed" -eq 0 ] || doc_exit=1
      emit R4_DOC_AUDIT_EXIT "$doc_exit"
      expect R4_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy "$NODE" ./node_modules/.bin/eslint src/pages/MerchantManagement.jsx src/utils/merchantView.js
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0 errors=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      errors="$(grep -oE '[0-9]+ error' "$eslint_log" 2>/dev/null | tail -n 1 | grep -oE '[0-9]+' || true)"
      [ -n "$errors" ] || errors=0
      info "r5 eslint_rc=$eslint_rc errors=$errors"
      emit R5_ESLINT_ERRORS "$errors"
      emit R5_ESLINT_EXIT "$eslint_exit"
      expect R5_ESLINT_ERRORS "$errors" 0 || failed=1
      expect R5_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 80 "$eslint_log" >&2 || true
      fi
      local build_log="$WORK/r5-build.log" build_rc=0
      # Keep the host TMPDIR (e.g. /home/coder/var/tmp on the large root fs); forcing TMPDIR
      # into the worktree tmpfs can hit the /tmp quota (EDQUOT, Unknown system error -122).
      ( cd "$PC_DIR" || exit 2; heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0 build_index=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      [ -f "$PC_DIR/dist/index.html" ] && build_index=1
      info "r5 build_rc=$build_rc build_index=$build_index"
      emit R5_BUILD_EXIT "$build_exit"
      emit R5_BUILD_INDEX "$build_index"
      expect R5_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R5_BUILD_INDEX "$build_index" 1 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 80 "$build_log" >&2 || true
      fi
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
  for m in r1 r2 r3 r4 r5; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"; then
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
