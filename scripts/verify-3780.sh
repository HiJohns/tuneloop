#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3780.sh — evidence runner for #3780
#   PC 富文本光标插入/上传中状态 + 后端媒体孤儿每日 GC + 移动端会员手册独立页
#
# 用法：bash scripts/verify-3780.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]
#   r1  docs/evidence/3780/R1-richtext-unit.txt
#       node --test 共享纯函数单测（选区捕获/上传态/重复触发/失败复位/负例 + #3733 回归）
#   r2  docs/evidence/3780/R2-richtext-dom.txt
#       esbuild + headless Chromium 真实 DOM：光标中部插入/overlay/重复点击阻断/保存
#   r3  docs/evidence/3780/R3-media-orphan-gc.txt
#       SQLite services 测试（保存对账/宽限期 GC/定时维护入口）+ 静态调度接线断言
#   r4  docs/evidence/3780/R4-mobile-handbook-page.txt
#       vitest jsdom render/fireEvent/screen：会员手册独立页 H5 + weapp 路由
#   r5  docs/evidence/3780/R5-mobile-regression.txt
#       npm run smoke 全量 + #3377/#3612/#3765 定向回归 + 负例
#   r6  docs/evidence/3780/R6-pc-backend-build.txt
#       PC ESLint + fresh PC build + backend go build ./...
#   r7  docs/evidence/3780/R7-mobile-build.txt
#       移动端 ESLint + fresh H5/weapp build + wxml 探针 + app.json 路由
#   r8  docs/evidence/3780/R8-docs-static.txt
#       ui.md / media_directory.md 文档口径静态断言
#   all 顺序生成 r1..r8 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3780/plan.md）。
#   * 重命令（node/npm/eslint/go）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7|r8) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7 r8); shift ;;
    *)
      echo "usage: bash scripts/verify-3780.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3780.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3780
PC_DIR="$REPO/frontend-pc"
MOBILE_DIR="$REPO/frontend-mobile"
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

finish_exit_token() { # finish_exit_token R1_EXIT
  local name="$1"
  emit "$name" "$ROW_FAILED"
  [ "$ROW_FAILED" = "0" ] || info "CHECK:$name=MISMATCH actual=$ROW_FAILED expected=0"
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-richtext-unit.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-richtext-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-media-orphan-gc.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-mobile-handbook-page.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-mobile-regression.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-pc-backend-build.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-mobile-build.txt" ;;
    r8) printf '%s\n' "$OUT_DIR/R8-docs-static.txt" ;;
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

run_vitest_file() { # run_vitest_file <log> <testfile> [extra vitest args...]
  local log="$1" file="$2"
  shift 2
  local rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$file" --reporter=verbose "$@"
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$log.clean"
  return "$rc"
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
        heavy node --test tests/richTextEditor-3780.test.mjs \
          tests/richTextEditor-3733.test.mjs \
          tests/richTextEditorSingleSource-3733.test.mjs
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      info "r1 node_test_rc=$rc"
      [ "$rc" -eq 0 ] || ROW_FAILED=1
      [ "$rc" -eq 0 ] || tail -n 80 "$log.clean" >&2 || true
      check_tokens "$log.clean" \
        "RT3780_CURSOR_CAPTURED_AT_CLICK=1" \
        "RT3780_CURSOR_INSERT_AT_SAVED_RANGE=1" \
        "RT3780_SELECTION_RESTORED_AFTER_UPLOAD=1" \
        "RT3780_UPLOAD_STATE_START_END=1" \
        "RT3780_UPLOAD_STATE_RESET_ON_FAILURE=1" \
        "RT3780_DUPLICATE_UPLOAD_BLOCKED=1" \
        "RT3780_NEGATIVE_NO_CAPTURE_RED=1" \
        "RT3780_NEGATIVE_NO_GUARD_RED=1"
      local regression=0
      if [ "$rc" -eq 0 ] \
        && [ "$(tok "$log.clean" T3733_CURSOR_INSERT_AT_SELECTION)" = "1" ] \
        && [ "$(tok "$log.clean" T3733_SHARED_COMPONENT_EXISTS)" = "1" ] \
        && [ "$(tok "$log.clean" T3733_NO_THIRD_COPY)" = "1" ]; then
        regression=1
      fi
      emit_check RT3780_3733_REGRESSION "$regression" 1
      finish_exit_token R1_EXIT
      return "$ROW_FAILED"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r2.log" rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3780-ui.mjs" ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      info "r2 ui_rc=$rc"
      [ "$rc" -eq 0 ] || ROW_FAILED=1
      if [ "$rc" -ne 0 ]; then
        tail -n 60 "$log.clean" >&2 || true
      fi
      check_tokens "$log.clean" \
        "UI3780_HANDBOOK_LOAD=1" \
        "UI3780_CURSOR_MIDDLE_INSERT=1" \
        "UI3780_NOT_INSERTED_AT_START=1" \
        "UI3780_UPLOAD_OVERLAY_VISIBLE=1" \
        "UI3780_DUPLICATE_CLICK_BLOCKED=1" \
        "UI3780_OVERLAY_GONE_AFTER_UPLOAD=1" \
        "UI3780_SAVE_PUT_HAS_CURSOR_IMAGE=1" \
        "UI3780_NO_JS_ERRORS=1" \
        "UI3780_NEGATIVE_AT_START_DETECTED=1"
      finish_exit_token R2_EXIT
      return "$ROW_FAILED"
      ;;
    r3)
      local log="$WORK/r3.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./services -run 'TestMediaRegistry|TestOrphanGC3780' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$log.clean"
      info "r3 go_test_rc=$rc"
      [ "$rc" -eq 0 ] || ROW_FAILED=1
      [ "$rc" -eq 0 ] || tail -n 100 "$log.clean" >&2 || true
      check_tokens "$log.clean" \
        "GO3780_RECONCILE_REMOVED_UNREFERENCED=1" \
        "GO3780_GC_DELETES_UNREFERENCED_AFTER_GRACE=1" \
        "GO3780_SCHEDULED_MAINTENANCE_RUNS_GC=1" \
        "GO3780_NEGATIVE_REFERENCED_KEPT=1" \
        "GO3780_NEGATIVE_FRESH_UNREFERENCED_KEPT=1"

      local cleanup_go="$REPO/backend/services/media_cleanup.go"
      local wired=0
      if awk '
        /func \(s \*MediaCleanupService\) Start\(\)/ { in_start=1 }
        in_start && /case <-s\.ticker\.C:/ { in_ticker=1; next }
        in_ticker && /case <-s\.done:/ { in_ticker=0 }
        in_ticker && /runScheduledMaintenance\(\)/ { ticker_ok=1 }
        /func \(s \*MediaCleanupService\) runScheduledMaintenance\(\) error/ { in_fn=1; next }
        in_fn && /^}/ { in_fn=0 }
        in_fn && /GCOrphans\(false\)/ { fn_ok=1 }
        END { exit (ticker_ok && fn_ok) ? 0 : 1 }
      ' "$cleanup_go"; then
        wired=1
      fi
      emit_check GO3780_SCHEDULER_WIRED "$wired" 1
      finish_exit_token R3_EXIT
      return "$ROW_FAILED"
      ;;
    r4)
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r4.log" rc=0
      run_vitest_file "$log" scripts/page-smoke/membership-handbook-3780.test.jsx || rc=$?
      info "r4 vitest_rc=$rc"
      [ "$rc" -eq 0 ] || ROW_FAILED=1
      [ "$rc" -eq 0 ] || tail -n 100 "$log.clean" >&2 || true
      check_tokens "$log.clean" \
        "M3780_ENTRY_VISIBLE=1" \
        "M3780_ENTRY_NAVIGATES_H5=1" \
        "M3780_INLINE_ACCORDION_REMOVED=1" \
        "M3780_PAGE_RENDERS_RICH=1" \
        "M3780_PAGE_FALLBACK_STATIC=1" \
        "M3780_H5_HEADER_BACK=1" \
        "M3780_WEAPP_ROUTE_MAP=1" \
        "M3780_WEAPP_NAVIGATE=1" \
        "M3780_WEAPP_NO_H5_HEADER=1" \
        "M3780_NEGATIVE_OLD_ACCORDION_RED=1"
      finish_exit_token R4_EXIT
      return "$ROW_FAILED"
      ;;
    r5)
      if ! node22_env >/dev/null; then return 2; fi
      # Full smoke suite
      local smoke_log="$WORK/r5-smoke.log" smoke_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run smoke
      ) > "$smoke_log" 2>&1 || smoke_rc=$?
      strip_ansi "$smoke_log" > "$smoke_log.clean"
      local failed_count=0
      if [ "$smoke_rc" -ne 0 ]; then
        failed_count="$(grep -oE '[0-9]+ failed' "$smoke_log.clean" | grep -oE '[0-9]+' | sort -n | tail -1)"
        [ -n "$failed_count" ] || failed_count=1
      fi
      local smoke_pass=0
      if [ "$smoke_rc" -eq 0 ] \
        && [ "$failed_count" = "0" ] \
        && grep -qE '[0-9]+ passed' "$smoke_log.clean" \
        && ! grep -qE '[0-9]+ failed' "$smoke_log.clean"; then
        smoke_pass=1
      fi
      info "r5 smoke_rc=$smoke_rc failed=$failed_count pass=$smoke_pass"
      if [ "$smoke_rc" -ne 0 ]; then tail -n 100 "$smoke_log.clean" >&2 || true; fi

      # #3377 membership scroll contract (flipped to independent page entry)
      local log3377="$WORK/r5-3377.log" rc3377=0
      run_vitest_file "$log3377" scripts/page-smoke/h5-scroll-contract-3377.test.jsx -t '#3377-MEMBERSHIP' || rc3377=$?
      local pass3377=0
      if [ "$rc3377" -eq 0 ] \
        && [ "$(tok "$log3377.clean" MEMBERSHIP_HANDBOOK_CLICKABLE)" = "1" ] \
        && [ "$(tok "$log3377.clean" MEMBERSHIP_CASES_PASS)" = "2" ]; then
        pass3377=1
      fi
      info "r5 3377_rc=$rc3377 pass=$pass3377"
      [ "$rc3377" -eq 0 ] || tail -n 60 "$log3377.clean" >&2 || true

      # #3612 account-cancel entry regression
      local log3612="$WORK/r5-3612.log" rc3612=0
      run_vitest_file "$log3612" scripts/page-smoke/account-cancel-entry-3612.test.jsx || rc3612=$?
      local pass3612=0
      if [ "$rc3612" -eq 0 ] \
        && [ "$(tok "$log3612.clean" H5_MEMBERSHIP_ENTRY)" = "1" ] \
        && [ "$(tok "$log3612.clean" H5_MEMBERSHIP_NAV)" = "1" ] \
        && [ "$(tok "$log3612.clean" WEAPP_MEMBERSHIP_NAV)" = "1" ]; then
        pass3612=1
      fi
      info "r5 3612_rc=$rc3612 pass=$pass3612"
      [ "$rc3612" -eq 0 ] || tail -n 60 "$log3612.clean" >&2 || true

      # #3765 H5 page header regression
      local log3765="$WORK/r5-3765.log" rc3765=0
      run_vitest_file "$log3765" scripts/page-smoke/h5-page-header-pages-3765.test.jsx || rc3765=$?
      local pass3765=0
      if [ "$rc3765" -eq 0 ] \
        && [ "$(tok "$log3765.clean" R2_MIGRATED_MEMBERSHIP)" = "1" ] \
        && [ "$(tok "$log3765.clean" R2_WEAPP_NO_HEADER)" = "1" ]; then
        pass3765=1
      fi
      info "r5 3765_rc=$rc3765 pass=$pass3765"
      [ "$rc3765" -eq 0 ] || tail -n 60 "$log3765.clean" >&2 || true

      emit_check R5_3377_MEMBERSHIP_PASS "$pass3377" 1
      emit_check R5_3612_PASS "$pass3612" 1
      emit_check R5_3765_PASS "$pass3765" 1
      emit_check R5_SMOKE_PASS "$smoke_pass" 1
      emit_check R5_SMOKE_FAILED_COUNT "$failed_count" 0

      # Negative: a log missing the expected token must not read as 1.
      local neg_log="$WORK/r5-negative.log"
      printf 'SOME_OTHER_TOKEN=1\n' > "$neg_log"
      local neg_red=0
      if [ "$(tok "$neg_log" MEMBERSHIP_HANDBOOK_CLICKABLE)" != "1" ]; then neg_red=1; fi
      emit_check R5_NEGATIVE_MISSING_TOKEN_RED "$neg_red" 1
      finish_exit_token R5_EXIT
      return "$ROW_FAILED"
      ;;
    r6)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r6-eslint.log" eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/utils/richTextEditor.js src/components/RichTextEditor.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      strip_ansi "$eslint_log" > "$eslint_log.clean"
      local eslint_undef
      eslint_undef="$(grep -o 'no-undef' "$eslint_log.clean" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$eslint_undef" ] || eslint_undef=0
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r6 pc_eslint_rc=$eslint_rc no_undef=$eslint_undef"
      [ "$eslint_rc" -eq 0 ] || tail -n 40 "$eslint_log.clean" >&2 || true
      emit_check T3780_PC_ESLINT_EXIT "$eslint_exit" 0
      emit_check T3780_PC_ESLINT_UNDEF "$eslint_undef" 0

      local build_log="$WORK/r6-pc-build.log" build_rc=0
      (
        cd "$PC_DIR" || exit 2
        TMPDIR="$WORK/tmp" heavy npm run build
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r6 pc_build_rc=$build_rc"
      [ "$build_rc" -eq 0 ] || tail -n 60 "$build_log" >&2 || true
      emit_check T3780_PC_BUILD_EXIT "$build_exit" 0

      local go_log="$WORK/r6-go-build.log" go_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$go_log" 2>&1 || go_rc=$?
      local go_exit=0
      [ "$go_rc" -eq 0 ] || go_exit=1
      info "r6 go_build_rc=$go_rc"
      [ "$go_rc" -eq 0 ] || tail -n 60 "$go_log" >&2 || true
      emit_check T3780_GO_BUILD_EXIT "$go_exit" 0
      finish_exit_token R6_EXIT
      return "$ROW_FAILED"
      ;;
    r7)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r7-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore \
          src/pages/MembershipCenter.jsx \
          src/pages/MembershipHandbook.jsx \
          src/App-H5.jsx \
          src/platform/navigation.js
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      strip_ansi "$eslint_log" > "$eslint_log.clean"
      local eslint_undef
      eslint_undef="$(grep -o 'no-undef' "$eslint_log.clean" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$eslint_undef" ] || eslint_undef=0
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r7 mobile_eslint_rc=$eslint_rc no_undef=$eslint_undef"
      [ "$eslint_rc" -eq 0 ] || tail -n 60 "$eslint_log.clean" >&2 || true
      emit_check T3780_MOBILE_ESLINT_EXIT "$eslint_exit" 0
      emit_check T3780_MOBILE_ESLINT_UNDEF "$eslint_undef" 0

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r7-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r7 h5_build_rc=$h5_rc"
      [ "$h5_rc" -eq 0 ] || tail -n 80 "$h5_log" >&2 || true
      emit_check T3780_MOBILE_BUILD_H5_EXIT "$h5_exit" 0

      local weapp_log="$WORK/r7-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r7 weapp_build_rc=$weapp_rc"
      [ "$weapp_rc" -eq 0 ] || tail -n 80 "$weapp_log" >&2 || true
      emit_check T3780_MOBILE_BUILD_WEAPP_EXIT "$weapp_exit" 0

      local native_tags=-1
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        native_tags="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
          --include='*.wxml' "$MOBILE_DIR/dist-weapp" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
        [ -n "$native_tags" ] || native_tags=0
      fi
      emit_check T3780_WEAPP_WXML_NATIVE_TAGS "$native_tags" 0

      local page_registered=0
      if [ -f "$MOBILE_DIR/dist-weapp/app.json" ] \
        && grep -Fq 'pages-weapp/membership-handbook/index' "$MOBILE_DIR/dist-weapp/app.json"; then
        page_registered=1
      fi
      emit_check T3780_WEAPP_PAGE_REGISTERED "$page_registered" 1
      finish_exit_token R7_EXIT
      return "$ROW_FAILED"
      ;;
    r8)
      local ui_doc="docs/spec/ui/ui.md"
      local media_doc="docs/topics/media/media_directory.md"
      local handbook_page=0 richtext_cursor=0 richtext_uploading=0 media_daily=0 negative_removed=0
      if grep -Fq '会员规则与权益手册独立页（#3780）' "$ui_doc" \
        && grep -Fq '/membership-handbook' "$ui_doc" \
        && grep -Fq 'membership-handbook-entry-row' "$ui_doc"; then
        handbook_page=1
      fi
      if grep -Fq 'captureSelection(quill)' "$ui_doc" \
        && grep -Fq 'savedRange.index' "$ui_doc"; then
        richtext_cursor=1
      fi
      if grep -Fq 'rich-text-upload-overlay' "$ui_doc" \
        && grep -Fq '上传中...' "$ui_doc"; then
        richtext_uploading=1
      fi
      if grep -Fq 'runScheduledMaintenance()' "$media_doc" \
        && grep -Fq 'GCOrphans(false)' "$media_doc"; then
        media_daily=1
      fi
      local old_probe='会员规则与权益手册 展开 ▼ 收起 ▲'
      local probe_detected=0
      case "$old_probe" in *'展开 ▼'*|*'收起 ▲'*) probe_detected=1 ;; esac
      local old_in_doc=0
      if grep -Fq '展开 ▼' "$ui_doc" || grep -Fq '收起 ▲' "$ui_doc"; then old_in_doc=1; fi
      if [ "$probe_detected" = "1" ] && [ "$old_in_doc" = "0" ]; then negative_removed=1; fi

      emit_check DOC3780_UI_HANDBOOK_PAGE "$handbook_page" 1
      emit_check DOC3780_UI_RICHTEXT_CURSOR "$richtext_cursor" 1
      emit_check DOC3780_UI_RICHTEXT_UPLOADING "$richtext_uploading" 1
      emit_check DOC3780_MEDIA_DAILY_GC "$media_daily" 1
      emit_check DOC3780_NEGATIVE_ACCORDION_REMOVED "$negative_removed" 1
      finish_exit_token R8_EXIT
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
  for m in r1 r2 r3 r4 r5 r6 r7 r8; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7 r8; do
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
