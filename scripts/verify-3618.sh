#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3618.sh — evidence runner for #3618
#   员工代收货路由修复：OrderDetail 两端入口改跳 /staff/deliver + 新页提交
#   PUT /api/warehouse/orders/:id/delivery（禁止 return-inspect）。
#
# 用法：
#   bash scripts/verify-3618.sh r1   # H5 入口 + 代收货页提交/门禁/负例（render/fireEvent）
#   bash scripts/verify-3618.sh r2   # weapp 入口 + navigation 映射 + 负例（render/fireEvent）
#   bash scripts/verify-3618.sh r3   # ESLint + 定向 vitest 回归 + fresh H5/weapp 构建 + wxml 探针
#   bash scripts/verify-3618.sh r4   # 路由注册/新页文件/核心文档静态断言
#   bash scripts/verify-3618.sh all  # 依次跑 r1..r4 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 provenance，末行 RESULT: PASS|FAIL 由合同对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件（P20）。
#   * Node 22（Taro v4 在 Node 24 下 `module is not defined`）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3618
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
SMOKE_3618="scripts/page-smoke/staff-deliver-confirm-3618.test.jsx"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

# fix commit 由 HEAD/FIX_REF 决定（不硬编码历史 commit）。
export FIX_REF="${FIX_REF:-HEAD}"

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

heavy() {
  bash "$HEAVY_RUN" --scope host --timeout 1800 -- "$@"
}

BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计产品代码改动。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(git rev-parse "${FIX_REF}^{commit}" 2>/dev/null)" || return 2
  if [ "$FIX_REF" != "HEAD" ] && ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
    echo "ERROR: FIX_REF=$FIX_REF is not an ancestor of HEAD (stale artifact reference)" >&2
    return 2
  fi
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    MODE_FAIL=1
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

info() { printf '# %s\n' "$*" | tee -a "$BODY" >/dev/null; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick_token LOG TOKEN — 取日志中最后一次 `TOKEN=<int>`。
pick_token() {
  local log="$1" token="$2"
  grep -oE "(^|[^A-Za-z0-9_])${token}=[0-9]+" "$log" 2>/dev/null | tail -n 1 | sed -E "s/.*${token}=//"
}

want_from_log() {
  local token="$1" expected="$2" log="$3" actual value
  actual="$(pick_token "$log" "$token")"
  value="${actual:-0}"
  emit "$token" "$value"
  if [ "$actual" != "$expected" ]; then
    info "MISMATCH $token expected=$expected actual=${actual:-<missing>}"
    MODE_FAIL=1
  fi
}

want_rc() {
  local token="$1" expected="$2" actual="$3"
  emit "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    info "MISMATCH $token expected=$expected actual=$actual"
    MODE_FAIL=1
  fi
}

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  mkdir -p "$(dirname "$artifact")"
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
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 15
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

run_vitest_cmd() { # <test files...> <logfile>
  local log="${@: -1}" rc=0
  local files=("${@:1:$#-1}")
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "${files[@]}" --reporter=verbose ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '✓|×|[A-Z0-9_]+=[0-9]+|Test Files|Tests ' "$log.clean" | tee -a "$BODY" >/dev/null || true
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1 — H5 入口 + 代收货页提交/门禁/负例
# ---------------------------------------------------------------------------
run_r1() {
  local log="$WORK/r1.log" rc=0
  run_vitest_cmd "$SMOKE_3618" -t "SDC3618-H5" "$log" || rc=$?
  want_from_log H5_ORDER_NAV_DELIVER 1 "$log.clean"
  want_from_log H5_ORDER_NAV_OLD_ROUTE 0 "$log.clean"
  want_from_log H5_ORDER_DELIVER_PAGE_TITLE 1 "$log.clean"
  want_from_log H5_DELIVERY_API_CALLED 1 "$log.clean"
  want_from_log H5_DELIVERY_BODY_OK 1 "$log.clean"
  want_from_log H5_RETURN_INSPECT_CALLS 0 "$log.clean"
  want_from_log H5_PHOTO_GATE_DISABLED 1 "$log.clean"
  want_from_log H5_SUCCESS_ALERT 1 "$log.clean"
  want_from_log H5_NEGATIVE_RED 1 "$log.clean"
  want_rc H5_VITEST_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R1-h5-staff-deliver.txt"
}

# ---------------------------------------------------------------------------
# r2 — weapp 入口 + navigation 映射 + 负例
# ---------------------------------------------------------------------------
run_r2() {
  local log="$WORK/r2.log" rc=0
  run_vitest_cmd "$SMOKE_3618" -t "SDC3618-WEAPP" "$log" || rc=$?
  want_from_log WEAPP_ORDER_NAV_DELIVER 1 "$log.clean"
  want_from_log WEAPP_NAV_TARGET_OK 1 "$log.clean"
  want_from_log WEAPP_ORDER_NAV_OLD_ROUTE 0 "$log.clean"
  want_from_log WEAPP_ROUTE_MAP_OK 1 "$log.clean"
  want_from_log WEAPP_NEGATIVE_RED 1 "$log.clean"
  want_rc WEAPP_VITEST_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R2-weapp-staff-deliver.txt"
}

# ---------------------------------------------------------------------------
# r3 — ESLint + 定向 vitest 回归 + fresh H5/weapp 构建 + wxml 探针
# ---------------------------------------------------------------------------
run_r3() {
  local eLog="$WORK/eslint.log" vLog="$WORK/vitest-r3.log" h5Log="$WORK/h5.log" waLog="$WORK/weapp.log"
  local eslint_rc=0 vitest_rc=0 h5_rc=0 weapp_rc=0 noUndef=0 raw=0

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint --no-ignore \
      src/pages/StaffDeliverConfirm.jsx \
      src/pages/OrderDetail.jsx \
      src/pages-weapp/order-detail/OrderDetail.jsx \
      src/platform/navigation.js \
      src/App-H5.jsx \
      "$SMOKE_3618" ) > "$eLog" 2>&1 || eslint_rc=$?
  strip_ansi "$eLog" > "$eLog.clean"
  tail -n 12 "$eLog.clean" | sed 's/^/# eslint /' | tee -a "$BODY" >/dev/null || true
  noUndef="$(grep -cE 'no-undef' "$eLog.clean" 2>/dev/null || true)"
  [ -n "$noUndef" ] || noUndef=0
  want_rc MOBILE_ESLINT_EXIT 0 "$eslint_rc"
  want_rc MOBILE_ESLINT_UNDEF 0 "$noUndef"

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "$SMOKE_3618" \
      scripts/page-smoke/missing-param-terminal-3392.test.jsx \
      scripts/page-smoke/fetch-failure-terminal-3414.test.jsx \
      scripts/page-smoke/terminal-state-3514.test.jsx \
      scripts/page-smoke/h5-path-param-routes-3390.test.jsx \
      scripts/page-smoke/staff-order-gate-2964.test.jsx \
      scripts/page-smoke/staff-instrument-detail-3229.test.jsx \
      --reporter=verbose ) > "$vLog" 2>&1 || vitest_rc=$?
  strip_ansi "$vLog" > "$vLog.clean"
  grep -E 'Test Files|Tests |FAIL' "$vLog.clean" | tail -n 10 | sed 's/^/# vitest /' | tee -a "$BODY" >/dev/null || true
  want_rc MOBILE_VITEST_EXIT 0 "$vitest_rc"

  rm -rf "$REPO/$FM/dist-h5" "$REPO/$FM/dist-weapp" 2>/dev/null || true
  ( cd "$REPO/$FM" && heavy npm run build:h5 ) > "$h5Log" 2>&1 || h5_rc=$?
  strip_ansi "$h5Log" | tail -n 8 | sed 's/^/# h5 /' | tee -a "$BODY" >/dev/null || true
  want_rc MOBILE_H5_BUILD_EXIT 0 "$h5_rc"

  ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$waLog" 2>&1 || weapp_rc=$?
  strip_ansi "$waLog" | tail -n 8 | sed 's/^/# weapp /' | tee -a "$BODY" >/dev/null || true
  want_rc MOBILE_WEAPP_BUILD_EXIT 0 "$weapp_rc"

  if [ -d "$REPO/$FM/dist-weapp" ]; then
    raw="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      --include='*.wxml' "$REPO/$FM/dist-weapp" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
  fi
  [ -n "$raw" ] || raw=0
  want_rc WEAPP_RAW_HTML_COUNT 0 "$raw"
  finish_artifact "$OUT_DIR/R3-regression-build.txt"
}

# ---------------------------------------------------------------------------
# r4 — 路由注册/新页文件/核心文档静态断言
# ---------------------------------------------------------------------------
run_r4() {
  local app_cfg="$FM/src/app.config.ts"
  local app_h5="$FM/src/App-H5.jsx"
  local nav="$FM/src/platform/navigation.js"
  local h5_detail="$FM/src/pages/OrderDetail.jsx"
  local wa_detail="$FM/src/pages-weapp/order-detail/OrderDetail.jsx"
  local ui_doc="docs/spec/ui/ui.md"
  local api_doc="docs/spec/api/api.md"
  local config_ok=1 pages_ok=1 ui_ok=1 api_ok=1

  grep -Fq "'pages/staff-deliver-confirm/index'" "$app_cfg" || config_ok=0
  grep -Fq "'pages-weapp/staff-deliver-confirm/index'" "$app_cfg" || config_ok=0
  grep -Fq 'path="/staff/deliver"' "$app_h5" || config_ok=0
  grep -Fq "match: '/staff/deliver'" "$nav" || config_ok=0
  grep -Fq "/pages-weapp/staff-deliver-confirm/index" "$nav" || config_ok=0
  grep -Fq '/staff/deliver?order_id=' "$h5_detail" || config_ok=0
  grep -Fq '/pages-weapp/staff-deliver-confirm/index?order_id=' "$wa_detail" || config_ok=0
  if grep -Fq 'navigate(`/staff/receive?order_id=' "$h5_detail"; then config_ok=0; fi
  if grep -Fq '/pages-weapp/staff-receive-confirm/index?order_id=' "$wa_detail"; then config_ok=0; fi

  test -f "$FM/src/pages/StaffDeliverConfirm.jsx" || pages_ok=0
  test -f "$FM/src/pages/staff-deliver-confirm/index.tsx" || pages_ok=0
  test -f "$FM/src/pages-weapp/staff-deliver-confirm/index.tsx" || pages_ok=0
  test -f "$FM/src/pages-weapp/staff-deliver-confirm/index.config.ts" || pages_ok=0

  grep -Fq 'StaffDeliverConfirm.jsx' "$ui_doc" || ui_ok=0
  grep -Fq '/staff/deliver' "$ui_doc" || ui_ok=0
  grep -Fq '代收货' "$ui_doc" || ui_ok=0
  grep -Fq 'PUT /api/warehouse/orders/:id/delivery' "$ui_doc" || ui_ok=0
  grep -Fq '归还接收确认' "$ui_doc" || ui_ok=0

  grep -Fq '员工代收货' "$api_doc" || api_ok=0
  grep -Fq 'site_admin' "$api_doc" || api_ok=0
  grep -Fq 'site_member' "$api_doc" || api_ok=0
  grep -Fq 'merchant_admin' "$api_doc" || api_ok=0
  grep -Fq 'system_admin' "$api_doc" || api_ok=0
  grep -Fq 'PUT /api/warehouse/orders/:id/delivery' "$api_doc" || api_ok=0
  grep -Fq '员工代收货，物流签收，开始租赁' "$api_doc" || api_ok=0

  want_rc ROUTE_3618_CONFIG 1 "$config_ok"
  want_rc ROUTE_3618_PAGE_FILES 1 "$pages_ok"
  want_rc DOC_UI_3618 1 "$ui_ok"
  want_rc DOC_API_3618 1 "$api_ok"
  finish_artifact "$OUT_DIR/R4-route-docs.txt"
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4; do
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
