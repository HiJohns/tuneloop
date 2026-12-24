#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3724.sh — evidence runner for #3724
#   转出申请审批通知主体/action_type 与 PC 消息中心/邀请管理 Tab 深链
#
# 用法：bash scripts/verify-3724.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3724/R1-backend-notify-content.txt
#       Go 编译 + 定向 handler 测试（真实路由 + PG + fake IAM）断言通知标题/正文/
#       action_type/收件人/组织昵称口径
#   r2  docs/evidence/3724/R2-pc-notif-tab-dom.txt
#       esbuild + headless Chromium 真实 DOM：消息中心点击路由 + 邀请管理 ?tab=transfer
#   r3  docs/evidence/3724/R3-pc-route-tests-build.txt
#       PC 路由纯函数 node --test + 既有回归 + ESLint(no-undef=0) + fresh npm run build
#   r4  docs/evidence/3724/R4-docs-sync.txt
#       api/ui/organization 三篇文档关键规则静态断言
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3724/plan.md）。
#   * 重命令（go/npm/eslint/node）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3724.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3724.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3724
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-notify-content.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-pc-notif-tab-dom.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-route-tests-build.txt" ;;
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

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3724}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3724}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      go_env
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      ( cd "$REPO/backend" || exit 2; heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
      local test_log="$WORK/r1-test.log" test_rc=0
      ( cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestSiteTransferNotifyContent3724$' -count=1 -v -timeout 10m
      ) > "$test_log" 2>&1 || test_rc=$?
      local build_exit=0 test_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      [ "$test_rc" -eq 0 ] || test_exit=1
      info "r1 go_build_rc=$build_rc go_test_rc=$test_rc"
      emit R1_GO_BUILD_EXIT "$build_exit"
      emit R1_GO_TEST_EXIT "$test_exit"
      expect R1_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R1_GO_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi
      if [ "$test_rc" -ne 0 ]; then
        echo "# test failure tail:" >&2
        strip_ansi "$test_log" | tail -n 120 >&2 || true
      fi
      local tokens=(
        T3724_APPLY_SUBJECT_OK T3724_REQUESTED_SUBJECT_OK
        T3724_APPROVE_SINGLE_SUBJECT_OK T3724_APPROVE_MULTI_SUBJECT_OK
        T3724_REJECT_SUBJECT_OK T3724_REJECT_REASON_IN_CONTENT
        T3724_ACTION_OK T3724_RECIPIENTS_OK T3724_ORG_NICKNAME_USED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r2)
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local ui_log="$WORK/r2-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy node "$REPO/scripts/verify-3724-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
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
        UI3724_NOTIF_APP_GO_HANDLE UI3724_NOTIF_APP_ROUTE_TRANSFER
        UI3724_NOTIF_INFO_NO_GO_HANDLE UI3724_NOTIF_INFO_NO_NAV
        UI3724_NOTIF_INVITE_ROUTE_STILL UI3724_TAB_DEEPLINK_TRANSFER
        UI3724_TAB_DEFAULT_INVITES UI3724_TAB_INVALID_FALLBACK
        UI3724_TAB_CLICK_SYNC_URL UI3724_NO_JS_ERRORS
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$ui_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local test_log="$WORK/r3-node-test.log" test_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy node --test tests/notificationRoute-3724.test.mjs tests/notificationRoute-3656.test.mjs tests/siteMemberIA-3492.test.mjs
      ) > "$test_log" 2>&1 || test_rc=$?
      local node_exit=0
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r3 node_test_rc=$test_rc"
      emit T3724_PC_NODE_TEST_EXIT "$node_exit"
      expect T3724_PC_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:" >&2
        tail -n 80 "$test_log" >&2 || true
      fi
      local route_tokens=(
        T3724_ROUTE_APP_TRANSFER T3724_ROUTE_INFO_NULL
        T3724_ROUTE_INVITE_LEGACY T3724_ROUTE_REPAIR_REGRESSION
      )
      for token in "${route_tokens[@]}"; do
        local v
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done

      local eslint_log="$WORK/r3-eslint.log" eslint_rc=0
      ( cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint src/utils/notificationRoute.js src/pages/InviteManagement.jsx src/components/NotificationCenter.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      local no_undef
      no_undef="$(grep -o 'no-undef' "$eslint_log" 2>/dev/null | wc -l | tr -d ' ')"
      [ -n "$no_undef" ] || no_undef=0
      info "r3 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit T3724_PC_ESLINT_EXIT "$eslint_exit"
      emit T3724_PC_ESLINT_UNDEF "$no_undef"
      expect T3724_PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect T3724_PC_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint failure tail:" >&2
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local build_log="$WORK/r3-build.log" build_rc=0
      ( cd "$PC_DIR" || exit 2; TMPDIR="$WORK/tmp" heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r3 build_rc=$build_rc"
      emit T3724_PC_BUILD_EXIT "$build_exit"
      expect T3724_PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R3_CMD_EXIT "$cmd_exit"
      expect R3_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local failed=0
      local api_doc="docs/spec/api/api.md"
      local ui_doc="docs/spec/ui/ui.md"
      local case_doc="docs/cases/organization.md"

      local api_route=0 api_info=0 api_subject=0
      if grep -qF '/staff/invites?tab=transfer' "$api_doc" && grep -qF 'member_transfer_application' "$api_doc"; then api_route=1; fi
      if grep -qF 'action_type=info' "$api_doc" && grep -qF '不展示「去处理」' "$api_doc"; then api_info=1; fi
      if grep -qF '目标成员姓名' "$api_doc" && grep -qF '申请网点名' "$api_doc"; then api_subject=1; fi

      local ui_tab=0 ui_info=0 ui_subject=0
      if grep -qF '?tab=transfer' "$ui_doc"; then ui_tab=1; fi
      if grep -qF '不展示「去处理」' "$ui_doc"; then ui_info=1; fi
      if grep -qF '目标成员姓名' "$ui_doc" && grep -qF '申请网点名' "$ui_doc"; then ui_subject=1; fi

      local case_route=0 case_subject=0
      if grep -qF '/staff/invites?tab=transfer' "$case_doc"; then case_route=1; fi
      if grep -qF '目标成员姓名' "$case_doc" && grep -qF '申请网点名' "$case_doc"; then case_subject=1; fi

      emit DOC3724_API_ROUTE "$api_route"
      emit DOC3724_API_INFO_ACTION "$api_info"
      emit DOC3724_API_SUBJECT "$api_subject"
      emit DOC3724_UI_TAB_QUERY "$ui_tab"
      emit DOC3724_UI_INFO_NO_GO "$ui_info"
      emit DOC3724_UI_SUBJECT "$ui_subject"
      emit DOC3724_CASE_ROUTE "$case_route"
      emit DOC3724_CASE_SUBJECT "$case_subject"
      expect DOC3724_API_ROUTE "$api_route" 1 || failed=1
      expect DOC3724_API_INFO_ACTION "$api_info" 1 || failed=1
      expect DOC3724_API_SUBJECT "$api_subject" 1 || failed=1
      expect DOC3724_UI_TAB_QUERY "$ui_tab" 1 || failed=1
      expect DOC3724_UI_INFO_NO_GO "$ui_info" 1 || failed=1
      expect DOC3724_UI_SUBJECT "$ui_subject" 1 || failed=1
      expect DOC3724_CASE_ROUTE "$case_route" 1 || failed=1
      expect DOC3724_CASE_SUBJECT "$case_subject" 1 || failed=1
      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R4_CMD_EXIT "$cmd_exit"
      expect R4_CMD_EXIT "$cmd_exit" 0 || failed=1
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
