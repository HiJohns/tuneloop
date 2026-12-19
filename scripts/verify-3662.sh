#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3662.sh — evidence runner for #3662
#   维修服务加价表单拆分「加工时费」与「物料费」（后端契约/迁移/移动端渲染/回归/文档）
#
# 用法：bash scripts/verify-3662.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
#   r1  docs/evidence/3662/R1-backend-adjust-split.txt
#       Go handler tests: split 校验/落库/补差/结算（可选+必选、接受+拒绝）、legacy 兼容、负例
#   r2  docs/evidence/3662/R2-migration-artifacts.txt
#       数据库纯数据工件登记测试 + 迁移 up/down 成对静态断言
#   r3  docs/evidence/3662/R3-adjust-split-ui.txt
#       vitest render: 拆分表单 + 用户详情拆分/历史兼容 + 表单/UI 负例
#   r4  docs/evidence/3662/R4-mobile-build-regression.txt
#       Node 22: ESLint（变更源文件）+ 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针
#   r5  docs/evidence/3662/R5-backend-regression.txt
#       go build ./... + handlers/bindmsg 定向回归
#   r6  docs/evidence/3662/R6-docs-version-check.txt
#       三份核心文档拆分口径静态断言 + 1.0.139 源码核对
#   all 顺序生成 r1..r6 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3662/plan.md）。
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
    r1|r2|r3|r4|r5|r6) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6); shift ;;
    *)
      echo "usage: bash scripts/verify-3662.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3662.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3662
MOBILE_DIR="$REPO/frontend-mobile"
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-adjust-split.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-migration-artifacts.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-adjust-split-ui.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-mobile-build-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-backend-regression.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs-version-check.txt" ;;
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
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      local log="$WORK/r1-go.log" rc=0 failed=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestRepairService3662_' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(ADJ_SPLIT_[A-Z0-9_]+|LEGACY_QUOTE_MATERIAL_COMPAT|SPLIT_NEGATIVE_RED)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        ADJ_SPLIT_PAIR_REQUIRED ADJ_SPLIT_LABOR_REQUIRED ADJ_SPLIT_NEGATIVE_REJECTED ADJ_SPLIT_SUM_MISMATCH
        ADJ_SPLIT_DIFF_FROM_TOTAL ADJ_SPLIT_OPTIONAL_ACCEPT_SETTLE ADJ_SPLIT_OPTIONAL_DECLINE_ORIGINAL
        ADJ_SPLIT_MANDATORY_ACCEPT_SETTLE ADJ_SPLIT_MANDATORY_DECLINE_BASE
        ADJ_SPLIT_DETAIL_FIELDS ADJ_SPLIT_TIMELINE_NOTIFY LEGACY_QUOTE_MATERIAL_COMPAT SPLIT_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit BACKEND_ADJ_SPLIT_TEST_EXIT "$exit_token"
      expect BACKEND_ADJ_SPLIT_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      local failed=0
      local log="$WORK/r2-db.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./database -run '^TestMigrationArtifacts3662|^TestMigrationFiles3662' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" | tail -n 20 >&2 || true
      info "r2 db_test_exit=$rc"
      local db_exit=0
      [ "$rc" -eq 0 ] || db_exit=1
      emit MIGRATION_TEST_EXIT "$db_exit"
      expect MIGRATION_TEST_EXIT "$db_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      local r2_tokens="$WORK/r2-tokens.txt"
      strip_ansi "$log" > "$r2_tokens" || true
      local negative_missing=0
      [ "$(tok "$r2_tokens" MIGRATION_NEGATIVE_MISSING_DETECTED)" = "1" ] && negative_missing=1
      emit MIGRATION_NEGATIVE_MISSING_DETECTED "$negative_missing"
      expect MIGRATION_NEGATIVE_MISSING_DETECTED "$negative_missing" 1 || failed=1

      local up="backend/database/migrations/20261219001_repair_service_adjust_split_3662.up.sql"
      local down="backend/database/migrations/20261219001_repair_service_adjust_split_3662.down.sql"
      local up_labor=0 up_material=0 down_drops=0 paired=0
      if [ -f "$up" ]; then
        grep -qiE 'add column if not exists adjust_labor_cents' "$up" && up_labor=1
        grep -qiE 'add column if not exists adjust_material_cents' "$up" && up_material=1
      fi
      if [ -f "$down" ]; then
        if grep -qiE 'drop column if exists adjust_labor_cents' "$down" && \
           grep -qiE 'drop column if exists adjust_material_cents' "$down"; then
          down_drops=1
        fi
      fi
      [ -f "$up" ] && [ -f "$down" ] && paired=1
      local artifact_labor=0 artifact_material=0
      if grep -Fq '{20261219001, "repair_requests", "adjust_labor_cents"' backend/database/db.go && \
         grep -Fq 'json:"adjust_labor_cents"' backend/models/models.go; then
        artifact_labor=1
      fi
      if grep -Fq '{20261219001, "repair_requests", "adjust_material_cents"' backend/database/db.go && \
         grep -Fq 'json:"adjust_material_cents"' backend/models/models.go; then
        artifact_material=1
      fi
      emit MIGRATION_ARTIFACT_LABOR "$artifact_labor"
      emit MIGRATION_ARTIFACT_MATERIAL "$artifact_material"
      emit MIGRATION_PAIRED "$paired"
      expect MIGRATION_ARTIFACT_LABOR "$artifact_labor" 1 || failed=1
      expect MIGRATION_ARTIFACT_MATERIAL "$artifact_material" 1 || failed=1
      expect MIGRATION_PAIRED "$paired" 1 || failed=1
      info "r2 up_labor=$up_labor up_material=$up_material down_drops=$down_drops"
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then return 2; fi
      local failed=0
      local log="$WORK/r3-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-split-3662.test.jsx \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r3 vitest_exit=$rc"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE '(TECH_SPLIT_[A-Z0-9_]+|USER_SPLIT_[A-Z0-9_]+|MYREPAIRS_[A-Z0-9_]+|SPLIT_UI_NEGATIVE_RED|MYREPAIRS_SPLIT_NEGATIVE_RED)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        TECH_SPLIT_FIELDS_VISIBLE TECH_SPLIT_TOTAL_DISPLAY TECH_SPLIT_OPTIONAL_PAYLOAD
        TECH_SPLIT_MANDATORY_VALIDATION TECH_SPLIT_MANDATORY_PAYLOAD
        USER_SPLIT_BREAKDOWN_VISIBLE USER_SPLIT_DIFF_FROM_TOTAL USER_SPLIT_LEGACY_COMPAT
        MYREPAIRS_SPLIT_DIFF_FROM_TOTAL MYREPAIRS_LEGACY_COMPAT MYREPAIRS_SPLIT_NEGATIVE_RED
        SPLIT_UI_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      emit SPLIT_UI_TEST_EXIT "$vitest_exit"
      expect SPLIT_UI_TEST_EXIT "$vitest_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps; then return 2; fi
      local failed=0
      local eslint_log="$WORK/r4-eslint.log" eslint_json="$WORK/r4-eslint.json" eslint_rc=0
      local files=(
        src/components/RepairServiceAdjustForm.jsx
        src/pages/RepairServiceDetail.jsx
        src/pages/MyRepairs.jsx
        src/utils/repairService.js
      )
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" "${files[@]}"
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      if node22_env >/dev/null 2>&1; then
        no_undef="$(node -e '
          const fs = require("fs");
          let n = 0;
          try {
            const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
            for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
          } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
          console.log(n);
        ' "$eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      fi
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$no_undef" 0 || failed=1
      local myrepairs_eslint_included=0
      if node22_env >/dev/null 2>&1; then
        myrepairs_eslint_included="$(node -e '
          const fs = require("fs");
          let ok = 0;
          try {
            const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
            const paths = data.map((f) => String(f.filePath || ""));
            const hasMyRepairs = paths.some((p) => p.endsWith("/src/pages/MyRepairs.jsx"));
            const hasHelper = paths.some((p) => p.endsWith("/src/utils/repairService.js"));
            ok = hasMyRepairs && hasHelper ? 1 : 0;
          } catch (e) { ok = 0; }
          console.log(ok);
        ' "$eslint_json" 2>/dev/null || echo 0)"
      fi
      emit MYREPAIRS_ESLINT_INCLUDED "$myrepairs_eslint_included"
      expect MYREPAIRS_ESLINT_INCLUDED "$myrepairs_eslint_included" 1 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local vitest_log="$WORK/r4-vitest.log" vitest_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-split-3662.test.jsx \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx \
          scripts/page-smoke/repair-service-detail-3657.test.jsx \
          scripts/page-smoke/repair-merchant-tech-3613.test.jsx
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      [ "$vitest_rc" -eq 0 ] || vitest_exit=1
      info "r4 vitest_rc=$vitest_rc"
      emit MOBILE_REGRESSION_EXIT "$vitest_exit"
      expect MOBILE_REGRESSION_EXIT "$vitest_exit" 0 || failed=1
      local myrepairs_regression_included=0
      if grep -qE 'MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1' "$vitest_log" && \
         grep -qE 'MYREPAIRS_LEGACY_COMPAT=1' "$vitest_log"; then
        myrepairs_regression_included=1
      fi
      emit MYREPAIRS_REGRESSION_INCLUDED "$myrepairs_regression_included"
      expect MYREPAIRS_REGRESSION_INCLUDED "$myrepairs_regression_included" 1 || failed=1
      if [ "$vitest_rc" -ne 0 ]; then
        echo "# regression vitest failure tail:" >&2
        strip_ansi "$vitest_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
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
        node22_env >/dev/null || exit 2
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
      return "$failed"
      ;;
    r5)
      local failed=0
      local build_log="$WORK/r5-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r5 go_build_exit=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local handler_log="$WORK/r5-handler.log" handler_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -count=1 \
          -run '^(TestRepairService_|TestRepairService3622|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_|TestRepairService3662)'
      ) > "$handler_log" 2>&1 || handler_rc=$?
      local handler_exit=0
      [ "$handler_rc" -eq 0 ] || handler_exit=1
      info "r5 handler_regression_exit=$handler_rc"
      emit BACKEND_REGRESSION_EXIT "$handler_exit"
      expect BACKEND_REGRESSION_EXIT "$handler_exit" 0 || failed=1
      if [ "$handler_rc" -ne 0 ]; then
        echo "# handler regression failure tail:" >&2
        strip_ansi "$handler_log" | tail -n 100 >&2 || true
      fi

      local bindmsg_log="$WORK/r5-bindmsg.log" bindmsg_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./bindmsg -count=1 \
          -run '^(TestBindErrorMessage2603|TestFieldLabel3028|TestBindMessageScoped2608|TestFieldLabelCoverageForMigrationFamily)$'
      ) > "$bindmsg_log" 2>&1 || bindmsg_rc=$?
      local bindmsg_exit=0
      [ "$bindmsg_rc" -eq 0 ] || bindmsg_exit=1
      info "r5 bindmsg_regression_exit=$bindmsg_rc"
      emit BINDMSG_REGRESSION_EXIT "$bindmsg_exit"
      expect BINDMSG_REGRESSION_EXIT "$bindmsg_exit" 0 || failed=1
      if [ "$bindmsg_rc" -ne 0 ]; then
        echo "# bindmsg regression failure tail:" >&2
        strip_ansi "$bindmsg_log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r6)
      local failed=0
      local cases="docs/cases/repair-service.md"
      local api="docs/spec/api/api.md"
      local ui="docs/spec/ui/ui.md"

      local cases_ok=0
      if grep -Fq 'adjust_labor_cents' "$cases" && grep -Fq 'adjust_material_cents' "$cases" && \
         grep -Fq '新工时费' "$cases" && grep -Fq '新物料费' "$cases"; then
        cases_ok=1
      fi
      local cases_list_diff_ok=0
      if grep -Fq '列表待补差与详情/后端同口径' "$cases"; then
        cases_list_diff_ok=1
      fi
      local api_ok=0
      if grep -Fq 'adjust_labor_cents' "$api" && grep -Fq 'adjust_material_cents' "$api"; then
        api_ok=1
      fi
      local ui_ok=0
      if grep -Fq '工时费（元）' "$ui" && grep -Fq '物料费（元；材料/配件费，可空）' "$ui" && \
         grep -Fq '加价后工时费' "$ui" && grep -Fq '加价后物料费' "$ui"; then
        ui_ok=1
      fi
      local old_removed=0
      if ! grep -Fq '不参与加价补差' "$api"; then
        old_removed=1
      fi
      local version_ok=0
      local v139
      v139="$(git show 002ef21c3:VERSION 2>/dev/null | tr -d '[:space:]')"
      local form139
      form139="$(git show 002ef21c3:frontend-mobile/src/components/RepairServiceAdjustForm.jsx 2>/dev/null || true)"
      if [ "$v139" = "1.0.139" ] && \
         printf '%s' "$form139" | grep -Fq 'adjust_type' && \
         printf '%s' "$form139" | grep -Fq 'new_quote_cents'; then
        version_ok=1
      fi
      emit DOCS_CASES_SPLIT_LABOR_MATERIAL "$cases_ok"
      emit DOCS_CASES_LIST_DIFF_SAME_SOURCE "$cases_list_diff_ok"
      emit DOCS_API_SPLIT_FIELDS "$api_ok"
      emit DOCS_UI_SPLIT_FORM "$ui_ok"
      emit DOCS_OLD_MATERIAL_EXCLUDED_REMOVED "$old_removed"
      emit VERSION_139_HAS_ADJUST_TYPE "$version_ok"
      expect DOCS_CASES_SPLIT_LABOR_MATERIAL "$cases_ok" 1 || failed=1
      expect DOCS_CASES_LIST_DIFF_SAME_SOURCE "$cases_list_diff_ok" 1 || failed=1
      expect DOCS_API_SPLIT_FIELDS "$api_ok" 1 || failed=1
      expect DOCS_UI_SPLIT_FORM "$ui_ok" 1 || failed=1
      expect DOCS_OLD_MATERIAL_EXCLUDED_REMOVED "$old_removed" 1 || failed=1
      expect VERSION_139_HAS_ADJUST_TYPE "$version_ok" 1 || failed=1
      local static_exit=0
      [ "$failed" -eq 0 ] || static_exit=1
      emit DOCS_VERSION_CHECK_EXIT "$static_exit"
      expect DOCS_VERSION_CHECK_EXIT "$static_exit" 0 || failed=1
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
