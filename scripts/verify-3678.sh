#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3678.sh — evidence runner for #3678
#   人员管理编辑维修师：归属只读「直属商户（维修师傅）」+ 兼任角色（保留 repair_technician）
#
# 用法：bash scripts/verify-3678.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3678/R1-backend-tech-combo.txt
#       go build ./... + handlers 定向测试（TestTechCombo3678*：roles 集合/互斥/回收/零写入/徽标/repair_access）
#   r2  docs/evidence/3678/R2-pc-staff-edit-render.txt
#       PC Node 22 node:test（Vite SSR renderToStaticMarkup + 纯函数/payload）+ ESLint
#   r3  docs/evidence/3678/R3-build-regression.txt
#       go build + 定向回归 TestUpdateUser*；PC 既有 staffForm/staffOrgNickname 测试 + fresh npm run build
#   r4  docs/evidence/3678/R4-docs-sync.txt
#       核心文档静态契约断言（api.md/ui.md/permissions.md）+ 端点登记检查（UNKNOWN=0）
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3678/plan.md）。
#   * 重命令（go/node/npm/eslint）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3678.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3678.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3678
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-tech-combo.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-pc-staff-edit-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-build-regression.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs-sync.txt" ;;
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
  [ -x "$dir/node_modules/.bin/eslint" ] && return 0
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
        heavy go test ./handlers -run '^TestTechCombo3678' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE 'TECH_COMBO_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true

      local tests_exit=0
      [ "$rc" -eq 0 ] || tests_exit=1
      emit BACKEND_TESTS_EXIT "$tests_exit"
      expect BACKEND_TESTS_EXIT "$tests_exit" 0 || failed=1

      local tokens=(
        TECH_COMBO_STAFF_SET
        TECH_COMBO_ADMIN_SWITCH
        TECH_COMBO_ADMIN_RELATION_ADMIN
        TECH_COMBO_NO_SECOND_OWNER
        TECH_COMBO_CLEAR
        TECH_COMBO_SELF_HEAL
        TECH_COMBO_OWNER_PRESERVED
        TECH_COMBO_OWNER_DEMOTE_REJECTED
        TECH_COMBO_IAM_FAIL_ATOMIC
        TECH_COMBO_BOTH_REJECTED
        TECH_COMBO_SITE_ROLE_REJECTED
        TECH_COMBO_NON_TECH_REJECTED
        TECH_COMBO_SITE_DOMAIN_REJECTED
        TECH_COMBO_NO_HALF_WRITE_ON_REJECT
        TECH_COMBO_ROLE_STILL_FORBIDDEN
        TECH_COMBO_LOCAL_MIRROR
        TECH_COMBO_LOGIN_BADGE
        TECH_COMBO_BUSINESS_ROLE
        TECH_COMBO_REPAIR_ACCESS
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
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local tokens_file="$WORK/r2-tokens.txt"
      : > "$tokens_file"
      local test_log="$WORK/r2-node.log" test_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy env VERIFY_TOKEN_FILE="$tokens_file" node --test --test-reporter=tap tests/staffEditTechnician-3678.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      info "r2 node_test_exit=$test_rc"
      strip_ansi "$test_log" | grep -oE 'PC_[A-Z0-9_]+=[0-9-]+' >> "$tokens_file" || true

      local test_exit=0
      [ "$test_rc" -eq 0 ] || test_exit=1
      emit PC_TEST_EXIT "$test_exit"
      expect PC_TEST_EXIT "$test_exit" 0 || failed=1

      local tokens=(
        PC_TECH_AFFILIATION_READONLY
        PC_TECH_NO_SITE_SELECT
        PC_TECH_SECONDARY_UI
        PC_TECH_PAYLOAD_STAFF_KEEPS_TECH
        PC_TECH_PAYLOAD_SWITCH_ADMIN
        PC_TECH_PAYLOAD_CLEAR
        PC_TECH_BOTH_REJECTED
        PC_TECH_NON_TECH_UNCHANGED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      if [ "$test_rc" -ne 0 ]; then
        echo "# node --test failure tail:" >&2
        strip_ansi "$test_log" | tail -n 100 >&2 || true
      fi

      local eslint_log="$WORK/r2-eslint.log" eslint_json="$WORK/r2-eslint.json" eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/utils/staffForm.js src/pages/StaffEdit.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef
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
      info "r2 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit PC_ESLINT_EXIT "$eslint_exit"
      emit PC_ESLINT_UNDEF "$no_undef"
      expect PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect PC_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local build_log="$WORK/r3-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r3 go_build_exit=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local reg_log="$WORK/r3-go-test.log" reg_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestUpdateUser|^TestWxIdentityMergeBadges3243$' -count=1
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 go_regression_exit=$reg_rc"
      emit BACKEND_REGRESSION_EXIT "$reg_exit"
      expect BACKEND_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# go regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 80 >&2 || true
      fi

      local existing_log="$WORK/r3-existing.log" existing_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/staffForm.test.mjs tests/staffOrgNickname-3301.test.mjs
      ) > "$existing_log" 2>&1 || existing_rc=$?
      local existing_exit=0
      [ "$existing_rc" -eq 0 ] || existing_exit=1
      info "r3 pc_existing_exit=$existing_rc"
      emit PC_EXISTING_TESTS_EXIT "$existing_exit"
      expect PC_EXISTING_TESTS_EXIT "$existing_exit" 0 || failed=1
      if [ "$existing_rc" -ne 0 ]; then
        echo "# pc existing tests failure tail:" >&2
        strip_ansi "$existing_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local pc_build_log="$WORK/r3-pc-build.log" pc_build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      local pc_build_exit=0
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      info "r3 pc_build_rc=$pc_build_rc"
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then
        echo "# pc build failure tail:" >&2
        tail -n 40 "$pc_build_log" >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      local failed=0
      local api="docs/spec/api/api.md"
      local ui="docs/spec/ui/ui.md"
      local perm="docs/spec/permissions.md"

      local api_doc=1
      for anchor in '10.18.6.2' 'roles' 'repair_technician' 'merchant_staff' 'merchant_admin' '不能同时兼任' '维修师傅为商户级角色' '未保存任何更改' '保持 OWNER'; do
        if ! grep -Fq -- "$anchor" "$api"; then api_doc=0; fi
      done
      local ui_doc=1
      for anchor in '直属商户（维修师傅）' '兼任角色' '商户直属员工' '商户管理员' '#2580' '不追加'; do
        if ! grep -Fq -- "$anchor" "$ui"; then ui_doc=0; fi
      done
      local perm_doc=1
      for anchor in '维修师兼任口径' '不能同时兼任' 'merchant_staff' 'merchant_admin' 'repair_access' 'ADMIN' '单 OWNER'; do
        if ! grep -Fq -- "$anchor" "$perm"; then perm_doc=0; fi
      done

      local ep_out="$WORK/r4-endpoint.log" ep_rc=0
      bash scripts/api-endpoint-check.sh --check docs/evidence/3678/plan.md > "$ep_out" 2>&1 || ep_rc=$?
      local unknown
      unknown="$(grep -oE 'UNKNOWN=[0-9]+' "$ep_out" | tail -n 1 | cut -d= -f2)"
      if [ -z "$unknown" ]; then unknown=1; fi
      local docs_exit=0
      if [ "$api_doc" != "1" ] || [ "$ui_doc" != "1" ] || [ "$perm_doc" != "1" ] || [ "$unknown" != "0" ] || [ "$ep_rc" -ne 0 ]; then
        docs_exit=1
      fi
      info "r4 api_doc=$api_doc ui_doc=$ui_doc perm_doc=$perm_doc endpoint_unknown=$unknown endpoint_rc=$ep_rc"
      emit API_DOC_ANCHOR "$api_doc"
      emit UI_DOC_ANCHOR "$ui_doc"
      emit PERM_DOC_ANCHOR "$perm_doc"
      emit ENDPOINT_UNKNOWN "$unknown"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect API_DOC_ANCHOR "$api_doc" 1 || failed=1
      expect UI_DOC_ANCHOR "$ui_doc" 1 || failed=1
      expect PERM_DOC_ANCHOR "$perm_doc" 1 || failed=1
      expect ENDPOINT_UNKNOWN "$unknown" 0 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
      if [ "$ep_rc" -ne 0 ]; then
        echo "# endpoint check failure tail:" >&2
        tail -n 20 "$ep_out" >&2 || true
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
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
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
