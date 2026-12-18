#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3169.sh — evidence runner for #3169
#   S2 前端：我的 → 会员中心 → 注销账号入口与独立二次确认页（H5 + weapp；#3612 迁入会员中心）
#
# 用法：
#   bash scripts/verify-3169.sh r1     # 会员中心危险入口 + 协议页无入口（真实 render + fireEvent）
#   bash scripts/verify-3169.sh r2     # 确认页渲染：影响说明 / 两个输入框 / 48px 按钮
#   bash scripts/verify-3169.sh r3     # 逐字确认客户端拦截（不匹配零请求）
#   bash scripts/verify-3169.sh r4     # 阻断态 40921 / 40922
#   bash scripts/verify-3169.sh r5     # 错误分支 40923 / 42900 / 42300 / 40924 / 50000
#   bash scripts/verify-3169.sh r6     # 成功态：清会话 + toast + 回首页
#   bash scripts/verify-3169.sh r7     # weapp 构建产物（页面 bundle + 原生标签探针）
#   bash scripts/verify-3169.sh r8     # H5 构建（薄壳 + h5Pages 登记）
#   bash scripts/verify-3169.sh r9     # ESLint 零 no-undef（4 个可 lint 改动文件；.ts 由 R7/R8 构建校验）
#   bash scripts/verify-3169.sh r10    # ui.md §2.26 口径
#   bash scripts/verify-3169.sh all    # 依次跑 r1..r10 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3169），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按 `## Evidence Contract` 对账；token 唯一源是计划合同）。
#   * 重命令（vitest / npm run build:* / npx eslint）经 heavy-run.sh 走 host 锁，
#     锁只覆盖单条命令；Node 22（Taro v4 在 Node 24 下 `module is not defined`）。
#   * 不跑全量测试套件（P20）：只跑本单页面用例 + 两条构建。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3169
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
SMOKE_FILE="scripts/page-smoke/account-cancel-3169.test.jsx"
UI_DOC="docs/spec/ui/ui.md"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

work_base="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp"
mkdir -p "$work_base" 2>/dev/null || true
WORK="$(mktemp -d "$work_base/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# Node 22（Taro v4 在 Node 24 下报 `module is not defined in ES module scope`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    if [ -x "$cand" ]; then NODE_BIN="$cand"; break; fi
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node v22 not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"

# heavy 只包一条命令；不要用 --dir 覆盖锁目录（那是锁目录覆盖参数，不是工作目录）。
# 调用方已经 cd 到 frontend-mobile。
heavy() {
  bash "$HEAVY_RUN" --timeout 1800 -- "$@"
}

BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout），值必须是整数或 `-`。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# want TOKEN EXPECTED ACTUAL — 匹配则 emit EXPECTED，否则 emit 0 并置红。
want() {
  local token="$1" expected="$2" actual="${3:-}"
  if [ "$actual" = "$expected" ]; then
    emit "$token" "$expected"
  else
    emit "$token" 0
    printf '# MISMATCH %s expected=%s actual=%s\n' "$token" "$expected" "${actual:-<empty>}" | tee -a "$BODY"
    MODE_FAIL=1
  fi
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY" >/dev/null; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# tok LOG NAME — 取用例最后一次输出的 `NAME=<int>`。
tok() {
  grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | tail -1 | sed -E "s/.*$2=//"
}

# run_vitest <row-tag> <logfile>
run_vitest() {
  local tag="$1" log="$2" rc
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "$SMOKE_FILE" -t "$tag" --reporter=verbose ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '✓|×|R[0-9]_[A-Z0-9_]+=|time_advance|ordering|Test Files|Tests ' "$log.clean" | tee -a "$BODY" >/dev/null
  printf 'vitest_exit=%s\n' "$rc" | tee -a "$BODY" >/dev/null
  printf '%s\n' "$rc"
}

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  mkdir -p "$(dirname "$artifact")"
  # 先落 provenance + body，再做合同对账：否则本行产物在自身对账时还不存在
  # （contract-tokens --verify 逐行检查全部产物）。
  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  printf '%s\n' "$result_line" >> "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 12
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# r1..r6 — 页面用例（真实 render / fireEvent，token 由用例 console.info 输出）
# ---------------------------------------------------------------------------
run_vitest_row() {
  local tag="$1" artifact="$2" log="$WORK/vitest.log"
  local rc
  rc="$(run_vitest "$tag" "$log")"
  if [ "$rc" != "0" ]; then
    printf '# vitest non-zero exit for %s\n' "$tag" | tee -a "$BODY" >/dev/null
    MODE_FAIL=1
  fi
  case "$tag" in
    'R1')
      want R1_RENDER_ERRORS 0 "$(tok "$log.clean" R1_RENDER_ERRORS)"
      want R1_ENTRY_PRESENT 1 "$(tok "$log.clean" R1_ENTRY_PRESENT)"
      want R1_ENTRY_NAV 1 "$(tok "$log.clean" R1_ENTRY_NAV)"
      want R1_AGREEMENT_ROWS 8 "$(tok "$log.clean" R1_AGREEMENT_ROWS)"
      ;;
    'R2')
      want R2_RENDER_ERRORS 0 "$(tok "$log.clean" R2_RENDER_ERRORS)"
      want R2_NOTICE_ITEMS 4 "$(tok "$log.clean" R2_NOTICE_ITEMS)"
      want R2_CONFIRM_INPUT 1 "$(tok "$log.clean" R2_CONFIRM_INPUT)"
      want R2_PASSWORD_INPUT 1 "$(tok "$log.clean" R2_PASSWORD_INPUT)"
      want R2_SUBMIT_BUTTON 1 "$(tok "$log.clean" R2_SUBMIT_BUTTON)"
      want R2_SUBMIT_HEIGHT 48 "$(tok "$log.clean" R2_SUBMIT_HEIGHT)"
      ;;
    'R3')
      want R3_NO_REQUEST_ON_MISMATCH 1 "$(tok "$log.clean" R3_NO_REQUEST_ON_MISMATCH)"
      want R3_CONFIRM_INLINE_ERROR 1 "$(tok "$log.clean" R3_CONFIRM_INLINE_ERROR)"
      want R3_REQUEST_ON_MATCH 1 "$(tok "$log.clean" R3_REQUEST_ON_MATCH)"
      ;;
    'R4')
      want R4_ORDERS_RENDERED 1 "$(tok "$log.clean" R4_ORDERS_RENDERED)"
      want R4_ORDER_STATUS_CN 1 "$(tok "$log.clean" R4_ORDER_STATUS_CN)"
      want R4_ORDER_JUMP 1 "$(tok "$log.clean" R4_ORDER_JUMP)"
      want R4_BILLS_RENDERED 1 "$(tok "$log.clean" R4_BILLS_RENDERED)"
      want R4_BILL_AMOUNT_YUAN 1 "$(tok "$log.clean" R4_BILL_AMOUNT_YUAN)"
      want R4_BILL_TYPE_CN 1 "$(tok "$log.clean" R4_BILL_TYPE_CN)"
      want R4_BILL_JUMP 1 "$(tok "$log.clean" R4_BILL_JUMP)"
      want R4_SUBMIT_ENABLED 1 "$(tok "$log.clean" R4_SUBMIT_ENABLED)"
      ;;
    'R5')
      want R5_PASSWORD_RETAINED 1 "$(tok "$log.clean" R5_PASSWORD_RETAINED)"
      want R5_THROTTLE_SECONDS 60 "$(tok "$log.clean" R5_THROTTLE_SECONDS)"
      want R5_THROTTLE_SUBMIT_DISABLED 1 "$(tok "$log.clean" R5_THROTTLE_SUBMIT_DISABLED)"
      want R5_LOCKED_SECONDS 30 "$(tok "$log.clean" R5_LOCKED_SECONDS)"
      want R5_FORBIDDEN_NO_RETRY 1 "$(tok "$log.clean" R5_FORBIDDEN_NO_RETRY)"
      want R5_SERVER_ERROR_RETRY 1 "$(tok "$log.clean" R5_SERVER_ERROR_RETRY)"
      ;;
    'R6')
      want R6_RENDER_ERRORS 0 "$(tok "$log.clean" R6_RENDER_ERRORS)"
      want R6_TOKEN_CLEARED 1 "$(tok "$log.clean" R6_TOKEN_CLEARED)"
      want R6_PERMS_CLEARED 1 "$(tok "$log.clean" R6_PERMS_CLEARED)"
      want R6_TOAST_CALLS 1 "$(tok "$log.clean" R6_TOAST_CALLS)"
      want R6_HOME_RESET_CALLS 1 "$(tok "$log.clean" R6_HOME_RESET_CALLS)"
      ;;
  esac
  finish_artifact "$OUT_DIR/$artifact"
}

# ---------------------------------------------------------------------------
# r7 — weapp 构建产物：构建 exit + 页面 bundle + 原生 HTML 交互标签探针
# ---------------------------------------------------------------------------
run_r7() {
  local dist="$REPO/$FM/dist-weapp"
  rm -rf "$dist" 2>/dev/null || true
  local blog="$WORK/weapp-build.log" rc
  ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$blog" 2>&1
  rc=$?
  strip_ansi "$blog" | tail -n 15 | sed 's/^/# build /' | tee -a "$BODY" >/dev/null
  want R7_WEAPP_BUILD_EXIT 0 "$rc"

  local native=0 bundle=0
  if [ -d "$dist" ]; then
    native="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      --include='*.wxml' "$dist" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
    if [ -f "$dist/pages-weapp/account-cancel/index.js" ]; then bundle=1; fi
  fi
  [ -n "$native" ] || native=0
  want R7_WEAPP_NATIVE_TAGS 0 "$native"
  want R7_WEAPP_PAGE_BUNDLE 1 "$bundle"
  finish_artifact "$OUT_DIR/R7-weapp-probe.txt"
}

# ---------------------------------------------------------------------------
# r8 — H5 构建（薄壳 + h5Pages 登记必须能解析）
# ---------------------------------------------------------------------------
run_r8() {
  local blog="$WORK/h5-build.log" rc
  ( cd "$REPO/$FM" && heavy npm run build:h5 ) > "$blog" 2>&1
  rc=$?
  strip_ansi "$blog" | tail -n 15 | sed 's/^/# build /' | tee -a "$BODY" >/dev/null
  want R8_H5_BUILD_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R8-h5-build.txt"
}

# ---------------------------------------------------------------------------
# r9 — ESLint：改动文件 0 no-undef
# ---------------------------------------------------------------------------
run_r9() {
  # eslint.config.mjs 的 files 只匹配 js/jsx/mjs；app.config.ts 与 index.tsx 薄壳
  # 不进入 ESLint（由 R7/R8 构建解析覆盖），不能计为“已 lint”。这里统计真正被 ESLint
  # 检查的 4 个改动 JS/JSX 文件（3 个产品文件 + 测试文件，需 --no-ignore 绕开 test ignore）。
  local files=(
    "src/pages/AccountCancel.jsx"
    "src/pages/Setting.jsx"
    "src/App-H5.jsx"
    "scripts/page-smoke/account-cancel-3169.test.jsx"
  )
  local elog="$WORK/eslint.log" rc=0 existing=0 ignored=0 linted rel
  for rel in "${files[@]}"; do
    [ -f "$REPO/$FM/$rel" ] && existing=$((existing + 1))
  done
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint --no-ignore "${files[@]}" ) > "$elog" 2>&1
  rc=$?
  strip_ansi "$elog" | tail -n 20 | sed 's/^/# eslint /' | tee -a "$BODY" >/dev/null
  ignored="$(grep -cE 'File ignored because of a matching ignore pattern' "$elog" 2>/dev/null || true)"
  [ -n "$ignored" ] || ignored=0
  linted=$((existing - ignored))
  [ "$linted" -ge 0 ] || linted=0
  info "eslint_linted_files=$linted (app.config.ts / tsx shells are build-checked by R7/R8, not linted)"
  local no_undef
  no_undef="$(grep -cE 'no-undef' "$elog" 2>/dev/null || true)"
  [ -n "$no_undef" ] || no_undef=0
  want R9_ESLINT_EXIT 0 "$rc"
  want R9_ESLINT_NO_UNDEF 0 "$no_undef"
  want R9_ESLINT_FILES 4 "$linted"
  finish_artifact "$OUT_DIR/R9-eslint.txt"
}

# ---------------------------------------------------------------------------
# r10 — ui.md §2.26 口径（文档静态证据）
# ---------------------------------------------------------------------------
run_r10() {
  local section="$WORK/ui-226.md"
  awk '/^### 2[.]26 /{f=1; print; next} f && /^### /{exit} f{print}' "$UI_DOC" > "$section"
  local lines
  lines="$(wc -l < "$section" | tr -d ' ')"
  info "ui_md_section=2.26 lines=$lines"

  local section_hit=0
  [ "${lines:-0}" -ge 1 ] && section_hit=1
  want R10_UI_DOC_SECTION 1 "$section_hit"

  local fields=0
  grep -qF '逐字确认输入框' "$section" && fields=$((fields + 1))
  grep -qF '登录密码输入框' "$section" && fields=$((fields + 1))
  want R10_UI_DOC_FIELDS 2 "$fields"

  local blockers=0 code
  for code in 40921 40922 40923 42900 42300 40924; do
    grep -qF "$code" "$section" && blockers=$((blockers + 1))
  done
  want R10_UI_DOC_BLOCKERS 6 "$blockers"

  local success=0
  grep -qF '账号已注销' "$section" && grep -qF '回首页' "$section" && success=1
  want R10_UI_DOC_SUCCESS 1 "$success"
  finish_artifact "$OUT_DIR/R10-ui-doc.txt"
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1) run_vitest_row 'R1' 'R1-setting-entry.txt' ;;
    r2) run_vitest_row 'R2' 'R2-page-render.txt' ;;
    r3) run_vitest_row 'R3' 'R3-confirm-guard.txt' ;;
    r4) run_vitest_row 'R4' 'R4-blockers.txt' ;;
    r5) run_vitest_row 'R5' 'R5-error-branches.txt' ;;
    r6) run_vitest_row 'R6' 'R6-success.txt' ;;
    r7) run_r7 ;;
    r8) run_r8 ;;
    r9) run_r9 ;;
    r10) run_r10 ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4 r5 r6 r7 r8 r9 r10; do
      printf '=== pass %s mode %s ===\n' "$pass" "$mode"
      MODE="$mode"
      run_mode || [ "$pass" = "1" ] || overall=1
    done
  done
  if [ "$overall" = "0" ]; then
    echo "ALL_MODES: PASS"
    exit 0
  fi
  echo "ALL_MODES: FAIL"
  exit 1
fi

run_mode
exit $?
