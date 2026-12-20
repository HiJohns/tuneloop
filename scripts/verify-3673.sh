#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3673.sh — evidence runner for #3673
#   维修服务完成修理强制拍照留痕（后端校验/事务时间线/移动端拍照门禁/PC 详情照片/文档）
#
# 用法：bash scripts/verify-3673.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3673/R1-backend-complete-photos.txt
#       go build ./... + handlers 定向测试（完成照片契约/时间线/历史可读/既有守卫）
#   r2  docs/evidence/3673/R2-mobile-complete-photo-render.txt
#       vitest render: 工作台/详情拍照门禁 + 上传后提交 photos + 时间线照片 + Naive 负例
#   r3  docs/evidence/3673/R3-pc-detail-timeline-photos.txt
#       PC MerchantRepairList 详情 Modal 时间线照片（Chromium DOM 渲染）
#   r4  docs/evidence/3673/R4-regression-builds.txt
#       Node 22: ESLint + 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针 + PC build
#   r5  docs/evidence/3673/R5-docs-sync.txt
#       文档静态契约断言（api.md/ui.md/repair-service.md 同步）
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3673/plan.md）。
#   * 重命令（go/vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3673.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3673.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3673
MOBILE_DIR="$REPO/frontend-mobile"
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

# Test DB defaults (same convention as other repo verify runners).
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-complete-photos.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-complete-photo-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-detail-timeline-photos.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression-builds.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-sync.txt" ;;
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

ensure_frontend_deps() {
  local dir="$1"
  [ -x "$dir/node_modules/.bin/vitest" ] || [ -x "$dir/node_modules/.bin/eslint" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -d "$dir/node_modules" ]
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_exit=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local log="$WORK/r1-go.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestComplete3673|TestRepairService_|TestComplete2116|TestReceive2116|TestStart2116|TestDispatch2122|TestAdjust3622|TestRepairService3622|TestRepairService3662' -v -count=1
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(COMPLETE|BACKEND)_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true

      local tests_exit=0
      [ "$rc" -eq 0 ] || tests_exit=1
      emit BACKEND_TESTS_EXIT "$tests_exit"
      expect BACKEND_TESTS_EXIT "$tests_exit" 0 || failed=1

      local tokens=(
        COMPLETE_NO_BODY_REJECTED
        COMPLETE_EMPTY_PHOTOS_REJECTED
        COMPLETE_TOO_MANY_PHOTOS_REJECTED
        COMPLETE_STATUS_UNCHANGED_ON_REJECT
        COMPLETE_TIMELINE_PHOTOS_PERSISTED
        COMPLETE_GET_TIMELINE_PHOTOS
        COMPLETE_LEGACY_NO_PHOTO_READABLE
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-complete-photo-3673.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '(WORKBENCH|DETAIL|LEGACY|NEGATIVE)_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        WORKBENCH_COMPLETE_REQUIRES_PHOTO
        WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS
        DETAIL_COMPLETE_REQUIRES_PHOTO
        DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS
        DETAIL_TIMELINE_PHOTOS_VISIBLE
        LEGACY_TIMELINE_EMPTY_PHOTOS_OK
        NEGATIVE_NO_PHOTO_NOT_SUBMITTED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit COMPLETE_RENDER_TEST_EXIT "$exit_token"
      expect COMPLETE_RENDER_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r3-pc.log" rc=0
      (
        cd "$REPO" || exit 2
        heavy node scripts/verify-3673-pc.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r3 pc_render_exit=$rc"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE 'PC_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        PC_DETAIL_RENDER_EXIT
        PC_DETAIL_TIMELINE_PHOTOS_VISIBLE
        PC_DETAIL_LEGACY_EMPTY_PHOTOS_OK
        PC_DETAIL_EMPTY_NO_IMG
        PC_RENDER_FATAL
      )
      local expected=(0 1 1 1 0)
      local i=0
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${expected[$i]}" || failed=1
        i=$((i + 1))
      done
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# pc render failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r4-mobile-eslint.log" eslint_json="$WORK/r4-mobile-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/components/TechRepairSections.jsx src/pages/RepairServiceDetail.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 mobile_eslint_rc=$eslint_rc no_undef=$no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# mobile eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local regression_files=(
        scripts/page-smoke/repair-service-complete-photo-3673.test.jsx
        scripts/page-smoke/repair-service-detail-3657.test.jsx
        scripts/page-smoke/repair-service-detail-3661.test.jsx
        scripts/page-smoke/repair-service-adjust-3622.test.jsx
        scripts/page-smoke/repair-service-adjust-split-3662.test.jsx
        scripts/page-smoke/repair-visibility-3656.test.jsx
      )
      local vitest_log="$WORK/r4-vitest.log" vitest_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${regression_files[@]}"
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      [ "$vitest_rc" -eq 0 ] || vitest_exit=1
      info "r4 mobile_regression_rc=$vitest_rc"
      emit MOBILE_REGRESSION_EXIT "$vitest_exit"
      expect MOBILE_REGRESSION_EXIT "$vitest_exit" 0 || failed=1
      if [ "$vitest_rc" -ne 0 ]; then
        echo "# regression vitest failure tail:" >&2
        strip_ansi "$vitest_log" | tail -n 100 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r4 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local pc_eslint_log="$WORK/r4-pc-eslint.log" pc_eslint_json="$WORK/r4-pc-eslint.json" pc_eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$pc_eslint_json" \
          src/pages/admin/repair/MerchantRepairList.jsx
      ) > "$pc_eslint_log" 2>&1 || pc_eslint_rc=$?
      local pc_no_undef=0
      pc_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$pc_eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local pc_eslint_exit=0
      [ "$pc_eslint_rc" -eq 0 ] || pc_eslint_exit=1
      info "r4 pc_eslint_rc=$pc_eslint_rc no_undef=$pc_no_undef"
      emit PC_ESLINT_EXIT "$pc_eslint_exit"
      emit PC_ESLINT_UNDEF "$pc_no_undef"
      expect PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1
      expect PC_ESLINT_UNDEF "$pc_no_undef" 0 || failed=1
      if [ "$pc_eslint_rc" -ne 0 ]; then
        echo "# pc eslint output tail:" >&2
        tail -n 30 "$pc_eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local pc_build_log="$WORK/r4-pc-build.log" pc_build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      local pc_build_exit=0
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      info "r4 pc_build_rc=$pc_build_rc"
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then
        echo "# pc build failure tail:" >&2
        tail -n 40 "$pc_build_log" >&2 || true
      fi
      return "$failed"
      ;;
    r5)
      local failed=0
      local cases="docs/cases/repair-service.md"
      local api="docs/spec/api/api.md"
      local ui="docs/spec/ui/ui.md"

      local api_complete_path=0
      if grep -Fq 'POST /api/repair-services/:id/complete' "$api"; then api_complete_path=1; fi
      local api_photos=0
      if grep -Fq 'photos' "$api" && grep -Fq '请先拍照留档' "$api" && \
         grep -Fq '维修照片最多 9 张' "$api" && grep -Fq '≥1 张、≤9 张' "$api"; then
        api_photos=1
      fi
      local ui_photos=0
      if grep -Fq '完成修理拍照留档' "$ui" && grep -Fq '时间线照片' "$ui" && \
         grep -Fq 'PC 维修管理详情 Modal' "$ui"; then
        ui_photos=1
      fi
      local case_photos=0
      if grep -Fq '≥1 张' "$cases" && grep -Fq 'repair_completed' "$cases" && \
         grep -Fq 'PC 维修管理详情时间线可见' "$cases" && \
         grep -Fq '历史无照片记录保持可读' "$cases"; then
        case_photos=1
      fi
      local old_hits=0
      old_hits="$(grep -Fc 'done-repair' "$api" 2>/dev/null || true)"
      local docs_exit=0
      if [ "${old_hits:-0}" != "0" ]; then docs_exit=1; fi
      [ "$api_complete_path" = "1" ] && [ "$api_photos" = "1" ] && [ "$ui_photos" = "1" ] && [ "$case_photos" = "1" ] || docs_exit=1

      emit DOC_API_COMPLETE_PATH "$api_complete_path"
      emit DOC_API_COMPLETE_PHOTOS_REQUIRED "$api_photos"
      emit DOC_UI_COMPLETE_PHOTOS "$ui_photos"
      emit DOC_CASE_RS07_PHOTOS "$case_photos"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_API_COMPLETE_PATH "$api_complete_path" 1 || failed=1
      expect DOC_API_COMPLETE_PHOTOS_REQUIRED "$api_photos" 1 || failed=1
      expect DOC_UI_COMPLETE_PHOTOS "$ui_photos" 1 || failed=1
      expect DOC_CASE_RS07_PHOTOS "$case_photos" 1 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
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
