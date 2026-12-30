#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3824.sh — evidence runner for #3824
#   通知受众与登录上下文隔离（当前上下文默认 / 全部消息 / 来源标注）
#
# 用法：bash scripts/verify-3824.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
#   r1  docs/evidence/3824/R1-backend-context.txt
#       Go 真实 PG 定向测试 -run 'TestNotificationContext3824'
#   r2  docs/evidence/3824/R2-backend-audience-create.txt
#       Go 真实 PG 定向测试 -run 'TestNotificationAudienceCreate3824'
#   r3  docs/evidence/3824/R3-mobile-render.txt
#       Node 22 vitest jsdom 真实 render/fireEvent/screen/Profile 角标刷新
#   r4  docs/evidence/3824/R4-pc-message-center.txt
#       esbuild + headless Chromium 真实 DOM render PC NotificationCenter
#   r5  docs/evidence/3824/R5-build-migration-lint.txt
#       Go build + 迁移工件测试 + 6 文件 ESLint + fresh H5/weapp/PC build + wxml 探针
#   r6  docs/evidence/3824/R6-doc-sync.txt
#       只读核心文档静态审计（features/api/ui）
#   all 顺序执行 r1..r6 并统一对账回写 VERIFY/RESULT 行
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3824/plan.md。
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
      echo "usage: bash scripts/verify-3824.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3824.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3824
BACKEND_DIR="$REPO/backend"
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

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok_in() {
  local log="$1" name="$2" v
  v="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
    | grep -oE "${name}=[0-9-]+" | tail -n 1 | cut -d= -f2)"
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-context.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-backend-audience-create.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-mobile-render.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-pc-message-center.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-build-migration-lint.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-doc-sync.txt" ;;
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
  [ -e "$dir/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -e "$dir/node_modules" ]
}

run_go_row() {
  local row="$1" pattern="$2" prefix="$3"
  local log="$WORK/$row-go.log" rc=0
  (
    cd "$BACKEND_DIR" || exit 2
    heavy go test ./handlers -run "$pattern" -count=1 -v
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$WORK/clean-$row.log"
  info "$row go_test_exit=$rc"
  if [ "$rc" -ne 0 ]; then tail -n 120 "$WORK/clean-$row.log" >&2 || true; fi
  local failed=0 token v want
  local tokens
  if [ "$row" = "r1" ]; then
    tokens=(R1_CUSTOMER_CURRENT R1_STAFF_A_CURRENT R1_STAFF_B_CURRENT R1_LEGACY_HIDDEN_CURRENT R1_ALL_SELF_COUNT R1_OTHER_USER_HIDDEN R1_SOURCE_LABELS R1_UNREAD_CURRENT R1_MARK_ALL_A_ISOLATED R1_MARK_ALL_ALL_EXPLICIT R1_GROUP_LEGACY)
  else
    tokens=(R2_CREATE_CUSTOMER R2_CREATE_STAFF R2_CREATE_SITE_BROADCAST R2_CREATE_MERCHANT_ADMIN R2_SECOND_DOC_CUSTOMER R2_SECOND_DOC_HIDDEN_FROM_STAFF)
  fi
  for token in "${tokens[@]}"; do
    v="$(tok_in "$WORK/clean-$row.log" "$token")"
    want=1
    [ "$token" = "R1_ALL_SELF_COUNT" ] && want=4
    emit "$token" "$v"
    expect "$token" "$v" "$want" || failed=1
  done
  local go_exit=0
  [ "$rc" -eq 0 ] || go_exit=1
  emit "${prefix}_GO_TEST_EXIT" "$go_exit"
  expect "${prefix}_GO_TEST_EXIT" "$go_exit" 0 || failed=1
  return "$failed"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      run_go_row r1 'TestNotificationContext3824' R1 || failed=1
      return "$failed"
      ;;
    r2)
      run_go_row r2 'TestNotificationAudienceCreate3824' R2 || failed=1
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r3-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/notification-context-3824.test.jsx
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$WORK/clean-r3.log"
      info "r3 vitest_exit=$rc"
      if [ "$rc" -ne 0 ]; then tail -n 120 "$WORK/clean-r3.log" >&2 || true; fi
      local tokens=(R3_CURRENT_DEFAULT R3_ALL_TAB_SCOPE R3_SOURCE_GROUP_RENDER R3_GROUP_FILTER R3_MARK_ALL_CURRENT R3_MARK_ALL_ALL R3_H5_AND_WEAPP R3_PROFILE_BADGE_REFRESH)
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok_in "$WORK/clean-r3.log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R3_VITEST_EXIT "$test_exit"
      expect R3_VITEST_EXIT "$test_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$PC_DIR"; then echo "MISSING_INFRA: frontend-pc/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r4-ui.log" rc=0
      heavy node scripts/verify-3824-ui.mjs pc > "$log" 2>&1 || rc=$?
      info "r4 ui_exit=$rc"
      if [ "$rc" -ne 0 ]; then tail -n 80 "$log" >&2 || true; fi
      local tokens=(R4_PC_CURRENT_DEFAULT R4_PC_ALL_SWITCH R4_PC_SOURCE_LABEL R4_PC_MARK_ALL_CURRENT R4_PC_MARK_ALL_ALL)
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok_in "$log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      v="$(tok_in "$log" R4_PC_DOM_ERRORS)"
      emit R4_PC_DOM_ERRORS "$v"
      expect R4_PC_DOM_ERRORS "$v" 0 || failed=1
      local ui_exit=0
      [ "$rc" -eq 0 ] || ui_exit=1
      emit R4_UI_EXIT "$ui_exit"
      expect R4_UI_EXIT "$ui_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      if ! ensure_frontend_deps "$MOBILE_DIR" || ! ensure_frontend_deps "$PC_DIR"; then
        echo "MISSING_INFRA: frontend node_modules missing" >&2; return 2
      fi
      if ! node22_env >/dev/null; then return 2; fi

      local go_build_log="$WORK/r5-go-build.log" go_build_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go build ./... ) > "$go_build_log" 2>&1 || go_build_rc=$?
      local go_build_exit=0
      [ "$go_build_rc" -eq 0 ] || go_build_exit=1
      info "r5 go_build_rc=$go_build_rc"
      if [ "$go_build_rc" -ne 0 ]; then tail -n 60 "$go_build_log" >&2 || true; fi
      emit R5_GO_BUILD_EXIT "$go_build_exit"
      expect R5_GO_BUILD_EXIT "$go_build_exit" 0 || failed=1

      local mig_log="$WORK/r5-mig.log" mig_rc=0
      (
        cd "$BACKEND_DIR" || exit 2
        heavy go test ./database -run 'TestMigrationArtifacts3824|TestMigrationFiles3824' -count=1 -v
      ) > "$mig_log" 2>&1 || mig_rc=$?
      local mig_exit=0
      [ "$mig_rc" -eq 0 ] || mig_exit=1
      info "r5 migration_test_rc=$mig_rc"
      if [ "$mig_rc" -ne 0 ]; then tail -n 80 "$mig_log" >&2 || true; fi
      emit R5_MIGRATION_TEST_EXIT "$mig_exit"
      expect R5_MIGRATION_TEST_EXIT "$mig_exit" 0 || failed=1

      local mig_artifact=0
      if [ -s "$BACKEND_DIR/database/migrations/20261230001_notification_audience_3824.up.sql" ] \
        && [ -s "$BACKEND_DIR/database/migrations/20261230001_notification_audience_3824.down.sql" ] \
        && grep -Fq '{20261230001, "notifications", "audience"' "$BACKEND_DIR/database/db.go"; then
        mig_artifact=1
      fi
      emit R5_MIGRATION_ARTIFACT "$mig_artifact"
      expect R5_MIGRATION_ARTIFACT "$mig_artifact" 1 || failed=1

      local eslint_json="$WORK/r5-eslint.json" eslint_log="$WORK/r5-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$WORK/r5-eslint-mobile.json" \
          src/pages/Messages.jsx \
          src/pages/Profile.jsx \
          src/pages-weapp/Profile.jsx \
          src/services/api.js
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local pc_eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$WORK/r5-eslint-pc.json" \
          src/components/NotificationCenter.jsx \
          src/services/api.js
      ) >> "$eslint_log" 2>&1 || pc_eslint_rc=$?
      local stats
      stats="$(node -e '
        const fs = require("fs");
        let files = 0, n = 0, parseErr = 0;
        for (const p of process.argv.slice(1)) {
          try {
            const data = JSON.parse(fs.readFileSync(p, "utf8"));
            files += data.length;
            for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
          } catch (e) { parseErr++; }
        }
        console.log(`${files} ${n} ${parseErr}`);
      ' "$WORK/r5-eslint-mobile.json" "$WORK/r5-eslint-pc.json" 2>/dev/null || echo '0 999 1')"
      local lint_files lint_undef lint_parse lint_exit
      lint_files="$(printf '%s' "$stats" | awk '{print $1}')"
      lint_undef="$(printf '%s' "$stats" | awk '{print $2}')"
      lint_parse="$(printf '%s' "$stats" | awk '{print $3}')"
      [ -n "$lint_files" ] || lint_files=0
      [ -n "$lint_undef" ] || lint_undef=999
      [ -n "$lint_parse" ] || lint_parse=1
      lint_exit=0
      if [ "$eslint_rc" -ne 0 ] || [ "$pc_eslint_rc" -ne 0 ] || [ "$lint_parse" != "0" ]; then lint_exit=1; fi
      info "r5 eslint_rc=$eslint_rc/$pc_eslint_rc files=$lint_files no_undef=$lint_undef parse=$lint_parse"
      if [ "$lint_exit" -ne 0 ]; then tail -n 60 "$eslint_log" >&2 || true; fi
      emit R5_ESLINT_EXIT "$lint_exit"
      emit R5_ESLINT_UNDEF "$lint_undef"
      emit R5_ESLINT_FILES "$lint_files"
      expect R5_ESLINT_EXIT "$lint_exit" 0 || failed=1
      expect R5_ESLINT_UNDEF "$lint_undef" 0 || failed=1
      expect R5_ESLINT_FILES "$lint_files" 6 || failed=1

      local build_tmp="$HOME/.cache/tmp/opencode/verify-3824-build"
      rm -rf "$build_tmp"
      mkdir -p "$build_tmp/h5" "$build_tmp/weapp" "$build_tmp/pc"
      rm -rf "$MOBILE_DIR/dist" "$MOBILE_DIR/dist-weapp" "$PC_DIR/dist"
      ln -s "$build_tmp/h5" "$MOBILE_DIR/dist"
      ln -s "$build_tmp/weapp" "$MOBILE_DIR/dist-weapp"
      ln -s "$build_tmp/pc" "$PC_DIR/dist"

      local h5_log="$WORK/r5-build-h5.log" h5_rc=0
      ( cd "$MOBILE_DIR" || exit 2; heavy npm run build ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r5 h5_build_rc=$h5_rc"
      if [ "$h5_rc" -ne 0 ]; then tail -n 40 "$h5_log" >&2 || true; fi
      emit R5_H5_BUILD_EXIT "$h5_exit"
      expect R5_H5_BUILD_EXIT "$h5_exit" 0 || failed=1

      local weapp_log="$WORK/r5-build-weapp.log" weapp_rc=0
      ( cd "$MOBILE_DIR" || exit 2; heavy npm run build:weapp ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r5 weapp_build_rc=$weapp_rc"
      if [ "$weapp_rc" -ne 0 ]; then tail -n 40 "$weapp_log" >&2 || true; fi
      local raw_html_count=0
      local weapp_dist_real=""
      [ -d "$MOBILE_DIR/dist-weapp" ] && weapp_dist_real="$(realpath "$MOBILE_DIR/dist-weapp")"
      if [ -n "$weapp_dist_real" ] && [ -d "$weapp_dist_real" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$weapp_dist_real" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r5 weapp_raw_html_count=$raw_html_count"
      emit R5_WEAPP_BUILD_EXIT "$weapp_exit"
      emit R5_WEAPP_RAW_HTML "$raw_html_count"
      expect R5_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      expect R5_WEAPP_RAW_HTML "$raw_html_count" 0 || failed=1

      local pc_log="$WORK/r5-build-pc.log" pc_rc=0
      ( cd "$PC_DIR" || exit 2; heavy npm run build ) > "$pc_log" 2>&1 || pc_rc=$?
      local pc_exit=0
      [ "$pc_rc" -eq 0 ] || pc_exit=1
      info "r5 pc_build_rc=$pc_rc"
      if [ "$pc_rc" -ne 0 ]; then tail -n 40 "$pc_log" >&2 || true; fi
      emit R5_PC_BUILD_EXIT "$pc_exit"
      expect R5_PC_BUILD_EXIT "$pc_exit" 0 || failed=1

      rm -f "$MOBILE_DIR/dist" "$MOBILE_DIR/dist-weapp" "$PC_DIR/dist"
      rm -rf "$build_tmp"
      return "$failed"
      ;;
    r6)
      local features="$REPO/docs/spec/features.md"
      local api="$REPO/docs/spec/api/api.md"
      local ui="$REPO/docs/spec/ui/ui.md"
      local feat_ok=0 api_ok=0 ui_ok=0 doc_exit=1

      if [ -r "$features" ] \
        && grep -Fq '#3824' "$features" \
        && grep -Fq 'audience' "$features" \
        && grep -Fq 'customer' "$features" \
        && grep -Fq 'staff' "$features" \
        && grep -Fq 'legacy' "$features" \
        && grep -Fq 'scope=current' "$features" \
        && grep -Fq 'scope=all' "$features" \
        && grep -Fq 'source_group' "$features" \
        && grep -Fq 'source_name' "$features" \
        && grep -Fq '当前上下文' "$features" \
        && grep -Fq '全部消息' "$features" \
        && grep -Fq '历史通知' "$features"; then
        feat_ok=1
      fi
      if [ -r "$api" ] \
        && grep -Fq '#3824' "$api" \
        && grep -Fq 'scope=current' "$api" \
        && grep -Fq 'scope=all' "$api" \
        && grep -Fq 'group=all' "$api" \
        && grep -Fq 'audience' "$api" \
        && grep -Fq 'source_group' "$api" \
        && grep -Fq 'source_type' "$api" \
        && grep -Fq 'source_name' "$api" \
        && grep -Fq 'source_id' "$api" \
        && grep -Fq 'legacy' "$api" \
        && grep -Fq '历史通知' "$api" \
        && grep -Fq 'mark-all-read' "$api" \
        && grep -Fq 'unread-count' "$api" \
        && ! grep -Fq 'handler 按 user_id 过滤' "$api"; then
        api_ok=1
      fi
      if [ -r "$ui" ] \
        && grep -Fq '#3824' "$ui" \
        && grep -Fq '当前身份' "$ui" \
        && grep -Fq '全部消息' "$ui" \
        && grep -Fq '当前组织' "$ui" \
        && grep -Fq 'scope=current' "$ui" \
        && grep -Fq 'scope=all' "$ui" \
        && grep -Fq 'source_name' "$ui" \
        && grep -Fq '历史通知' "$ui" \
        && grep -Fq '当前登录上下文未读' "$ui" \
        && grep -Fq 'loginSuccess' "$ui"; then
        ui_ok=1
      fi
      if [ "$feat_ok" = 1 ] && [ "$api_ok" = 1 ] && [ "$ui_ok" = 1 ]; then doc_exit=0; fi
      info "r6 features=$feat_ok api=$api_ok ui=$ui_ok doc_exit=$doc_exit"
      emit R6_FEATURES_CONTRACT "$feat_ok"
      emit R6_API_CONTRACT "$api_ok"
      emit R6_UI_CONTRACT "$ui_ok"
      emit R6_DOC_AUDIT_EXIT "$doc_exit"
      expect R6_FEATURES_CONTRACT "$feat_ok" 1 || failed=1
      expect R6_API_CONTRACT "$api_ok" 1 || failed=1
      expect R6_UI_CONTRACT "$ui_ok" 1 || failed=1
      expect R6_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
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
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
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
