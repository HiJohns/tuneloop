#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3809.sh — evidence runner for #3809
#   PC 商户/网点成员添加弹窗：已注册账号重复命中后阻断 new_users 提交
#
# 用法：bash scripts/verify-3809.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3809/R1-member-duplicate-guard.txt
#       node --test 共享纯函数单测（重复命中阻断/既有分支/缺字段/脏值/旧实现负例）
#   r2  docs/evidence/3809/R2-member-duplicate-wiring.txt
#       node --test 两组件源码接线守卫 + 3 组变异负例
#   r3  docs/evidence/3809/R3-member-duplicate-ui.txt
#       esbuild + headless Chromium 真实 DOM：三场景重复命中阻断/强点拦截/邀请与绑定
#   r4  docs/evidence/3809/R4-lint-build-regression.txt
#       改动源文件 ESLint(no-undef=0) + fresh npm run build + 既有 #3276/#2939 定向回归
#   r5  docs/evidence/3809/R5-doc-sync.txt
#       docs/spec/ui/ui.md 商户「所有人」与网点成员弹窗 #3809 阻断说明静态审计
#   all 顺序生成 r1..r5 并统一对账
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3809/plan.md）。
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
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3809.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3809.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3809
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
    r1) printf '%s\n' "$OUT_DIR/R1-member-duplicate-guard.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-member-duplicate-wiring.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-member-duplicate-ui.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-lint-build-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-doc-sync.txt" ;;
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

collect_tokens() { # collect_tokens <log> <tokens...> ; returns 1 on mismatch
  local log="$1"; shift
  local failed=0 token v
  for token in "$@"; do
    v="$(tok "$log" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" 1 || failed=1
  done
  return "$failed"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r1-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/memberDuplicateGuard-3809.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r1 node_test_rc=$test_rc"
      emit GUARD_UNIT_EXIT "$node_exit"
      expect GUARD_UNIT_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 80 "$test_log" >&2 || true
      fi
      collect_tokens "$test_log" \
        GUARD_DUPLICATE_BLOCKS_NEW GUARD_EXISTING_ALLOWED GUARD_NO_DUPLICATE_VALID \
        GUARD_MISSING_FIELDS_BLOCKED GUARD_NAIVE_OLD_FORM_RED || failed=1
      return "$failed"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local test_log="$WORK/r2-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/memberDuplicateWiring-3809.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r2 node_test_rc=$test_rc"
      emit WIRING_EXIT "$node_exit"
      expect WIRING_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 80 "$test_log" >&2 || true
      fi
      collect_tokens "$test_log" \
        WIRING_HELPER_IMPORTED WIRING_VALIDITY_USES_GUARD \
        WIRING_SUBMIT_GUARD_BEFORE_NEW_USERS_POST WIRING_INVITE_KIND_RETAINED \
        WIRING_SITE_MODAL_GUARD WIRING_MUTATION_NEGATIVE_CAUGHT || failed=1
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local ui_log="$WORK/r3-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3809-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r3 ui_rc=$ui_rc"
      emit UI_RENDER_EXIT "$ui_exit"
      expect UI_RENDER_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 120 "$ui_log" >&2 || true
      fi
      collect_tokens "$ui_log" \
        UI_DUPLICATE_WARNING_SHOWN UI_CONFIRM_DISABLED_ON_DUPLICATE \
        UI_NO_NEW_USERS_POST_ON_DUPLICATE UI_FORCED_CLICK_BLOCKED \
        UI_SWITCH_EXISTING_VIEW UI_CROSS_TENANT_INVITE_KIND_CONTROL \
        UI_CROSS_TENANT_INVITE_SENT UI_INVITE_KIND_MATCHES_SELECTION \
        UI_SAME_TENANT_DIRECT_BIND UI_SITE_MODAL_DUPLICATE_BLOCKED \
        UI_NO_JS_ERRORS || failed=1
      return "$failed"
      ;;
    r4)
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_log="$WORK/r4-eslint.json" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --format json \
          src/utils/memberDuplicateGuard.js \
          src/components/MerchantMemberManagement.jsx \
          src/components/SiteMemberApplyModal.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local lint_undef
      lint_undef="$(grep -o '"ruleId": *"no-undef"' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$lint_undef" ] || lint_undef=0
      info "r4 eslint_rc=$eslint_rc no_undef=$lint_undef"
      emit LINT_EXIT "$eslint_exit"
      emit LINT_UNDEF "$lint_undef"
      expect LINT_EXIT "$eslint_exit" 0 || failed=1
      expect LINT_UNDEF "$lint_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 60 "$eslint_log" >&2 || true
      fi

      local build_log="$WORK/r4-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r4 build_rc=$build_rc"
      emit BUILD_EXIT "$build_exit"
      expect BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi

      local reg3276_log="$WORK/r4-3276.log" rc3276=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/inviteMerchantCrossTenant-3276.test.mjs
      ) > "$reg3276_log" 2>&1 || rc3276=$?
      local exit3276=0
      [ "$rc3276" -eq 0 ] || exit3276=1
      info "r4 existing_3276_rc=$rc3276"
      emit EXISTING_3276_EXIT "$exit3276"
      expect EXISTING_3276_EXIT "$exit3276" 0 || failed=1
      if [ "$rc3276" -ne 0 ]; then
        echo "# 3276 failure tail:" >&2
        tail -n 60 "$reg3276_log" >&2 || true
      fi

      local reg2939_log="$WORK/r4-2939.log" rc2939=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/siteMemberApply-2939.test.mjs tests/siteMemberApplyWiring-2939.test.mjs
      ) > "$reg2939_log" 2>&1 || rc2939=$?
      local exit2939=0
      [ "$rc2939" -eq 0 ] || exit2939=1
      info "r4 existing_2939_rc=$rc2939"
      emit EXISTING_2939_EXIT "$exit2939"
      expect EXISTING_2939_EXIT "$exit2939" 0 || failed=1
      if [ "$rc2939" -ne 0 ]; then
        echo "# 2939 failure tail:" >&2
        tail -n 60 "$reg2939_log" >&2 || true
      fi

      local regression_exit=0
      [ "$failed" -eq 0 ] && [ "$eslint_exit" -eq 0 ] && [ "$build_exit" -eq 0 ] \
        && [ "$exit3276" -eq 0 ] && [ "$exit2939" -eq 0 ] || regression_exit=1
      emit REGRESSION_EXIT "$regression_exit"
      expect REGRESSION_EXIT "$regression_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local ui_doc="docs/spec/ui/ui.md"
      local merchant_block=0 site_block=0
      if grep -qF '重复账号提交门禁（#3809）' "$ui_doc" \
        && grep -qF '「确认添加」必须禁用，提交守卫拒绝 `new_users` 创建请求' "$ui_doc" \
        && grep -qF '须先切「绑定现有用户」' "$ui_doc"; then
        merchant_block=1
      fi
      if grep -qF '#3809' "$ui_doc" \
        && grep -qF '命中已注册账号后「确认添加」必须禁用且提交守卫拒绝 `new_users` 请求' "$ui_doc" \
        && grep -qF '须先切「绑定现有用户」再提交' "$ui_doc"; then
        site_block=1
      fi
      info "r5 merchant_block=$merchant_block site_block=$site_block"
      emit DOC_UI_SPEC_MERCHANT_BLOCK "$merchant_block"
      emit DOC_UI_SPEC_SITE_BLOCK "$site_block"
      expect DOC_UI_SPEC_MERCHANT_BLOCK "$merchant_block" 1 || failed=1
      expect DOC_UI_SPEC_SITE_BLOCK "$site_block" 1 || failed=1
      local audit_exit=0
      [ "$failed" -eq 0 ] || audit_exit=1
      emit DOC_AUDIT_EXIT "$audit_exit"
      expect DOC_AUDIT_EXIT "$audit_exit" 0 || failed=1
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
