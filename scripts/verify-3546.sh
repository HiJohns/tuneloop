#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3546.sh — evidence runner for #3546
#   纯顾客个人中心误显示「设置登录账号」；needs_credentials 收口 + 入口并入个人资料
#
# 用法：bash scripts/verify-3546.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1 docs/evidence/3546/R1-needs-credentials.txt   GET /api/users/me 员工/纯顾客矩阵
#   r2 docs/evidence/3546/R2-profile-menu.txt        Profile 独立入口消失 + 个人资料菜单仍在
#   r3 docs/evidence/3546/R3-edit-profile-entry.txt  EditProfile 员工入口可见可点 + 三类负例
#   r4 docs/evidence/3546/R4-docs.txt                核心/用例文档同步
#   r5 docs/evidence/3546/R5-build-lint.txt          go build + ESLint no-undef
#   r6 docs/evidence/3546/R6-weapp-build.txt         weapp build + 原生 HTML 标签探针
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish；
#     token 的唯一源是 docs/evidence/3546/plan.md 的 ## Evidence Contract）。
#   * FIX_REF 可在 fix 提交后 pin 为不可变 commit（默认 HEAD）。
#   * 重命令（go test/build、vitest、eslint、build:weapp）经 heavy-run.sh（host 锁只覆盖单条命令）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3546.sh <r1..r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3546.sh <r1..r6> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3546
BACKEND_DIR="$REPO/backend"
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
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
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

node22_env() {
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
    return 0
  fi
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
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

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

emit_token_from_log() {
  local name="$1" file="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  if [ -n "$value" ]; then emit "$name" "$value"; fi
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3546 R1：GET /api/users/me needs_credentials 仅员工上下文为 true（含既有 #2446 员工断言）"
  local log="$WORK/r1.log" rc=2
  (
    cd "$BACKEND_DIR" || exit 2
    heavy go test ./handlers -run 'TestGetCurrentUser_3546_NeedsCredentialsStaffOnly|TestGetCurrentUser_2446_NeedsCredentials' -count=1 -v
  ) > "$log" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then
    grep -E 'NEEDS_CREDENTIALS=' "$log" | tail -20 | sed 's/^/  /'
    for t in \
      STAFF_PHONE_NEEDS_CREDENTIALS STAFF_CUSTOM_NEEDS_CREDENTIALS \
      CUSTOMER_PHONE_NEEDS_CREDENTIALS CUSTOMER_EMPTY_ROLE_NEEDS_CREDENTIALS CUSTOMER_CUSTOM_NEEDS_CREDENTIALS; do
      emit_token_from_log "$t" "$log"
    done
  else
    echo "GO_TEST_EXIT=$rc"
    tail -60 "$log" | sed 's/^/  /'
  fi
  verify_lib_finish "$ISSUE"
}

run_vitest_row() { # <row> <filter> <title> <token>...
  local row="$1" filter="$2" title="$3"
  shift 3
  verify_lib_provenance "$ISSUE" || return 2
  echo "# $title"
  local log="$WORK/vitest-$row.log" rc=2
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    verify_lib_finish "$ISSUE"
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/credentials-entry-3546.test.jsx -t "$filter"
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E "^(Tests |Test Files |not ok|FAIL )" "$log.clean" | tail -40
  if [ "$rc" -eq 0 ]; then
    for t in "$@"; do emit_token_from_log "$t" "$log.clean"; done
  else
    echo "VITEST_EXIT=$rc"
    tail -60 "$log.clean" | sed 's/^/# vitest: /'
  fi
  verify_lib_finish "$ISSUE"
}

row_r2() {
  run_vitest_row r2 "R2 " \
    "# #3546 R2：Profile 移除独立「设置登录账号」菜单行，员工/纯顾客均无入口，个人资料菜单仍渲染" \
    PROFILE_STANDALONE_CREDENTIALS_ROW PROFILE_MENU_PRESENT
}

row_r3() {
  run_vitest_row r3 "R3 " \
    "# #3546 R3：EditProfile 员工 weapp 入口可见可点并跳凭据页；纯顾客/无需求/H5 三类负例不渲染" \
    EDIT_CREDENTIAL_ENTRY_STAFF EDIT_CREDENTIAL_ENTRY_CLICK_NAV \
    EDIT_CREDENTIAL_ENTRY_CUSTOMER EDIT_CREDENTIAL_ENTRY_NEEDS_FALSE EDIT_CREDENTIAL_ENTRY_H5
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3546 R4：核心文档 ui.md/api.md 与用例 cases.md、h5-weapp-differences.md 同步"
  local ui="docs/spec/ui/ui.md" api="docs/spec/api/api.md"
  local cases="docs/cases/cases.md" h5="docs/cases/h5-weapp-differences.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local doc_ui=0 doc_api=0 doc_cases=0 doc_h5=0
  if [ "$(has_all "$ui" '#3546' '并入个人资料' '仅员工上下文' '纯顾客不显示' '设置登录账号')" = "1" ] \
     && ! grep -Fq -- '🔐 设置登录账号' "$ui" 2>/dev/null; then
    doc_ui=1
  fi
  if [ "$(has_all "$api" '#3546' '员工上下文' '纯顾客恒为' 'PUT /api/users/me' 'POST /api/wechat-bind/merge')" = "1" ]; then
    doc_api=1
  fi
  if [ "$(has_all "$cases" '#3546' '并入「个人资料」页' '纯顾客不显示')" = "1" ]; then
    doc_cases=1
  fi
  if [ "$(has_all "$h5" '#3546' '纯顾客不显示')" = "1" ]; then
    doc_h5=1
  fi
  emit DOC_UI_3546 "$doc_ui"
  emit DOC_API_3546 "$doc_api"
  emit DOC_CASES_3546 "$doc_cases"
  emit DOC_H5_DIFF_3546 "$doc_h5"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3546 R5：go build ./... + 改动 JSX ESLint no-undef 计数"
  local go_exit=2 no_undef=999
  (
    cd "$BACKEND_DIR" || exit 2
    heavy go build ./...
  ) > "$WORK/go-build.log" 2>&1
  go_exit=$?
  if [ "$go_exit" -ne 0 ]; then
    tail -40 "$WORK/go-build.log" | sed 's/^/# go-build: /'
  fi
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/eslint \
        src/pages-weapp/Profile.jsx \
        src/pages-weapp/profile/edit/EditProfile.jsx -f json
    ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    if [ -s "$WORK/eslint.json" ]; then
      no_undef="$(node -e 'const fs=require("fs"); const raw=fs.readFileSync(process.argv[1],"utf8"); try { const r=JSON.parse(raw); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/eslint.json")"
    else
      sed 's/^/# eslint: /' "$WORK/eslint.err"
    fi
    [ -n "$no_undef" ] || no_undef=999
  fi
  emit GO_BUILD_EXIT "$go_exit"
  emit ESLINT_NO_UNDEF "$no_undef"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3546 R6：weapp 构建 + dist-weapp wxml 原生 HTML 交互/媒体标签探针"
  local weapp_exit=2 raw_html=999
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy npm run build:weapp
    ) > "$WORK/weapp-build.log" 2>&1
    weapp_exit=$?
    if [ "$weapp_exit" -ne 0 ]; then
      tail -40 "$WORK/weapp-build.log" | sed 's/^/# weapp-build: /'
    fi
    if [ -d "$MOBILE_DIR/dist-weapp" ]; then
      raw_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
    fi
  fi
  emit WEAPP_BUILD_EXIT "$weapp_exit"
  emit WEAPP_NATIVE_HTML_TAGS "$raw_html"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-needs-credentials.txt" ;;
    r2) artifact="$OUT_DIR/R2-profile-menu.txt" ;;
    r3) artifact="$OUT_DIR/R3-edit-profile-entry.txt" ;;
    r4) artifact="$OUT_DIR/R4-docs.txt" ;;
    r5) artifact="$OUT_DIR/R5-build-lint.txt" ;;
    r6) artifact="$OUT_DIR/R6-weapp-build.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
      r6) row_r6 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
