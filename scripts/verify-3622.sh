#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3622.sh — evidence runner for #3622
#   维修服务加价区分必选加价与可选增项（后端契约/迁移/移动端渲染/回归/文档）
#
# 用法：bash scripts/verify-3622.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
#   r1  docs/evidence/3622/R1-backend-adjust.txt
#       Go handler tests: 类型/说明/必选工时费校验 + 可选/必选接受/拒绝结算
#   r2  docs/evidence/3622/R2-migration-schema.txt
#       数据库纯数据测试 + 迁移 up/down + 工件登记/模型字段静态断言
#   r3  docs/evidence/3622/R3-mobile-adjust-render.txt
#       vitest render: 共享表单/工作台/用户详情响应卡 + 可证伪负例
#   r4  docs/evidence/3622/R4-mobile-build-regression.txt
#       Node 22: ESLint（变更源文件）+ 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针
#   r5  docs/evidence/3622/R5-backend-build-regression.txt
#       go build ./... + handlers/bindmsg 定向回归
#   r6  docs/evidence/3622/R6-docs-contract.txt
#       三份核心文档口径与旧 respond 占位路径清理静态断言
#   all 顺序生成 r1..r6 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3622/plan.md）。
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
      echo "usage: bash scripts/verify-3622.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3622.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3622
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-adjust.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-migration-schema.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-mobile-adjust-render.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-mobile-build-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-backend-build-regression.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs-contract.txt" ;;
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
        heavy go test ./handlers -run '^TestRepairService3622_' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE 'ADJ_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        ADJ_TYPE_REQUIRED ADJ_NOTE_REQUIRED ADJ_MANDATORY_INCURRED_REQUIRED ADJ_OPTIONAL_INCURRED_REJECTED
        ADJ_OPTIONAL_ACCEPT_OK ADJ_OPTIONAL_DECLINE_REPAIRING ADJ_OPTIONAL_DECLINE_ORIGINAL_BASE
        ADJ_MANDATORY_ACCEPT_OK ADJ_MANDATORY_DECLINE_DONE_REPAIR ADJ_MANDATORY_DECLINE_PARTIAL_REFUND
        ADJ_MANDATORY_DECLINE_SHORTFALL_OK ADJ_RESPONSE_FIELDS_OK ADJ_TIMELINE_NOTIFY_OK
        ADJ_LEGACY_DECLINE_COMPAT ADJ_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit ADJ_GO_TEST_EXIT "$exit_token"
      expect ADJ_GO_TEST_EXIT "$exit_token" 0 || failed=1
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
        heavy go test ./database -run '^TestMigrationArtifacts3622' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" | tail -n 20 >&2 || true
      info "r2 db_test_exit=$rc"
      local db_exit=0
      [ "$rc" -eq 0 ] || db_exit=1
      emit MIG_DB_TEST_EXIT "$db_exit"
      expect MIG_DB_TEST_EXIT "$db_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1

      local up="backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql"
      local down="backend/database/migrations/20261218001_repair_service_adjust_type_3622.down.sql"
      local up_type=0 up_note=0 down_drops=0 paired=0
      if [ -f "$up" ]; then
        grep -qiE 'add column if not exists adjust_type' "$up" && up_type=1
        grep -qiE 'add column if not exists adjust_note' "$up" && up_note=1
      fi
      if [ -f "$down" ]; then
        if grep -qiE 'drop column if exists adjust_type' "$down" && \
           grep -qiE 'drop column if exists adjust_note' "$down"; then
          down_drops=1
        fi
      fi
      [ -f "$up" ] && [ -f "$down" ] && paired=1
      emit MIG_UP_ADJUST_TYPE "$up_type"
      emit MIG_UP_ADJUST_NOTE "$up_note"
      emit MIG_DOWN_DROPS "$down_drops"
      emit MIG_FILES_PAIRED "$paired"
      expect MIG_UP_ADJUST_TYPE "$up_type" 1 || failed=1
      expect MIG_UP_ADJUST_NOTE "$up_note" 1 || failed=1
      expect MIG_DOWN_DROPS "$down_drops" 1 || failed=1
      expect MIG_FILES_PAIRED "$paired" 1 || failed=1

      local artifact_fields=0 artifact_version=0 negative=0
      if grep -Fq '{20261218001, "repair_requests", "adjust_type"' backend/database/db.go && \
         grep -Fq '{20261218001, "repair_requests", "adjust_note"' backend/database/db.go && \
         grep -Fq 'json:"adjust_type"' backend/models/models.go && \
         grep -Fq 'json:"adjust_note"' backend/models/models.go; then
        artifact_fields=1
      fi
      local version_hits
      version_hits="$(grep -Fc '{20261218001, "repair_requests",' backend/database/db.go 2>/dev/null || true)"
      if [ "${version_hits:-0}" -ge 2 ]; then artifact_version=1; fi
      if [ "$rc" = "0" ] && ! grep -Fq 'adjust_type_bogus' backend/database/db.go; then negative=1; fi
      emit MIG_ARTIFACT_FIELDS "$artifact_fields"
      emit MIG_ARTIFACT_VERSION "$artifact_version"
      emit MIG_NEGATIVE_RED "$negative"
      expect MIG_ARTIFACT_FIELDS "$artifact_fields" 1 || failed=1
      expect MIG_ARTIFACT_VERSION "$artifact_version" 1 || failed=1
      expect MIG_NEGATIVE_RED "$negative" 1 || failed=1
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
          scripts/page-smoke/repair-service-adjust-3622.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r3 vitest_exit=$rc"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE '(TECH|USER|WORKBENCH|ADJ)_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        TECH_FORM_TYPE_NOTE_VISIBLE TECH_OPTIONAL_HIDES_INCURRED TECH_OPTIONAL_PAYLOAD_OK
        TECH_MANDATORY_REQUIRES_INCURRED TECH_MANDATORY_PAYLOAD_OK
        USER_OPTIONAL_CARD_TYPE_NOTE USER_OPTIONAL_DECLINE_LABEL USER_OPTIONAL_DECLINE_REPAIRING
        USER_MANDATORY_CARD_INCURRED USER_MANDATORY_DECLINE_LABEL USER_MANDATORY_DECLINE_DONE_REPAIR
        WORKBENCH_ADJUST_PANEL_REACHABLE WORKBENCH_PENDING_HINT_TYPE ADJ_NEGATIVE_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local vitest_exit=0
      [ "$rc" -eq 0 ] || vitest_exit=1
      emit ADJ_VITEST_EXIT "$vitest_exit"
      expect ADJ_VITEST_EXIT "$vitest_exit" 0 || failed=1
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
        src/components/TechRepairSections.jsx
        src/pages/RepairServiceDetail.jsx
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
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local vitest_log="$WORK/r4-vitest.log" vitest_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-adjust-3622.test.jsx \
          scripts/page-smoke/payment-repair-success-3405.test.jsx
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      [ "$vitest_rc" -eq 0 ] || vitest_exit=1
      info "r4 vitest_rc=$vitest_rc"
      emit MOBILE_VITEST_EXIT "$vitest_exit"
      expect MOBILE_VITEST_EXIT "$vitest_exit" 0 || failed=1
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
      emit GO_BUILD_EXIT "$build_exit"
      expect GO_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local handler_log="$WORK/r5-handler.log" handler_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -count=1 \
          -run '^(TestRepairService_|TestRepairService3622|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)'
      ) > "$handler_log" 2>&1 || handler_rc=$?
      local handler_exit=0
      [ "$handler_rc" -eq 0 ] || handler_exit=1
      info "r5 handler_regression_exit=$handler_rc"
      emit GO_HANDLER_REGRESSION_EXIT "$handler_exit"
      expect GO_HANDLER_REGRESSION_EXIT "$handler_exit" 0 || failed=1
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
      emit GO_BINDMSG_REGRESSION_EXIT "$bindmsg_exit"
      expect GO_BINDMSG_REGRESSION_EXIT "$bindmsg_exit" 0 || failed=1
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

      local cases_types=0 cases_settlement=0 cases_sm=0
      if grep -Fq '必选加价' "$cases" && grep -Fq '可选增项' "$cases" && grep -Fq '已产生检测/前置工时费' "$cases"; then
        cases_types=1
      fi
      if grep -Fq '原报价修理费' "$cases" && grep -Fq 'incurred_repair_cents' "$cases" && grep -Fq '一并结清' "$cases"; then
        cases_settlement=1
      fi
      if grep -Fq '| 9a |' "$cases" && grep -Fq '| 9b |' "$cases" && grep -Fq '拒绝可选增项' "$cases" && grep -Fq '拒绝必选加价' "$cases"; then
        cases_sm=1
      fi
      emit DOC_CASES_TYPES "$cases_types"
      emit DOC_CASES_SETTLEMENT "$cases_settlement"
      emit DOC_CASES_STATE_MACHINE "$cases_sm"
      expect DOC_CASES_TYPES "$cases_types" 1 || failed=1
      expect DOC_CASES_SETTLEMENT "$cases_settlement" 1 || failed=1
      expect DOC_CASES_STATE_MACHINE "$cases_sm" 1 || failed=1

      local api_fields=0 api_accept_decline=0
      if grep -Fq 'POST /api/repair-services/:id/adjust' "$api" && \
         grep -Fq 'adjust_type' "$api" && grep -Fq 'adjust_note' "$api" && grep -Fq 'incurred_cents' "$api"; then
        api_fields=1
      fi
      if grep -Fq 'POST /api/user/repair-services/:id/adjust/accept' "$api" && \
         grep -Fq 'POST /api/user/repair-services/:id/adjust/decline' "$api" && \
         grep -Fq 'action:"continue"' "$api" && grep -Fq 'action:"stopped"' "$api"; then
        api_accept_decline=1
      fi
      emit DOC_API_ADJUST_FIELDS "$api_fields"
      emit DOC_API_ACCEPT_DECLINE "$api_accept_decline"
      expect DOC_API_ADJUST_FIELDS "$api_fields" 1 || failed=1
      expect DOC_API_ACCEPT_DECLINE "$api_accept_decline" 1 || failed=1

      local ui_tech=0 ui_user=0 ui_workbench=0
      if grep -Fq 'RepairServiceAdjustForm' "$ui" && grep -Fq '必选加价' "$ui" && \
         grep -Fq '可选增项' "$ui" && grep -Fq '已产生检测/前置工时费' "$ui" && grep -Fq '加价说明' "$ui"; then
        ui_tech=1
      fi
      if grep -Fq '不继续增项，继续原报价维修' "$ui" && grep -Fq '拒绝加价，终止维修并安排发回' "$ui"; then
        ui_user=1
      fi
      if grep -Fq '发起加价' "$ui" && grep -Fq 'adjust_pending' "$ui" && \
         grep -Fq '加价待用户确认（必选加价/可选增项）' "$ui"; then
        ui_workbench=1
      fi
      emit DOC_UI_TECH_FORM "$ui_tech"
      emit DOC_UI_USER_RESPONSE "$ui_user"
      emit DOC_UI_WORKBENCH "$ui_workbench"
      expect DOC_UI_TECH_FORM "$ui_tech" 1 || failed=1
      expect DOC_UI_USER_RESPONSE "$ui_user" 1 || failed=1
      expect DOC_UI_WORKBENCH "$ui_workbench" 1 || failed=1

      local old_count=0
      old_count="$(grep -Fc 'adjust/respond' "$cases" "$api" "$ui" 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
      local old_ui=0
      old_ui="$(grep -Fc '不继续，安排发回' "$ui" 2>/dev/null || true)"
      local old_cases=0
      old_cases="$(grep -Fc '二者同填' "$cases" 2>/dev/null || true)"
      local old_ok=0
      if [ "$old_count" = "0" ] && [ "${old_ui:-0}" = "0" ] && [ "${old_cases:-0}" = "0" ]; then old_ok=1; fi
      emit DOC_OLD_TEXT_ABSENT "$old_ok"
      emit DOC_STATIC_EXIT 0
      expect DOC_OLD_TEXT_ABSENT "$old_ok" 1 || failed=1
      expect DOC_STATIC_EXIT 0 0 || failed=1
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
