#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3693.sh — evidence runner for #3693
#   注销账号页点击「注销账号」先经平台 dialog.confirm 二次确认
#
# 用法：
#   bash scripts/verify-3693.sh r1   # 二次确认渲染/交互（真实 render/fireEvent，H5+weapp）
#   bash scripts/verify-3693.sh r2   # ESLint + 定向 vitest 回归 + fresh H5/weapp 构建 + wxml 探针
#   bash scripts/verify-3693.sh r3   # 四份文档同步与端点注册表静态断言
#   bash scripts/verify-3693.sh all  # 依次跑 r1..r3 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 provenance（dirty 只统计产品代码，
#     排除 docs/evidence/3693 与 tmp），末行 RESULT: PASS|FAIL 由合同对账决定。
#   * 重命令逐条经 heavy-run.sh --scope host；不跑全量测试套件（P20）。
#   * Node 22（Taro v4 在 Node 24 下 `module is not defined`）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3693
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
SMOKE_3693="scripts/page-smoke/account-cancel-3693.test.jsx"
SMOKE_3169="scripts/page-smoke/account-cancel-3169.test.jsx"
SMOKE_3614="scripts/page-smoke/account-cancel-3614.test.jsx"
SMOKE_3630="scripts/page-smoke/account-cancel-3630.test.jsx"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

# fix commit 由 HEAD/FIX_REF 决定（不硬编码历史 commit）。
export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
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

# pick_token LOG TOKEN — 取日志中最后一次 `TOKEN=<int>`（vitest console.info 输出）。
pick_token() {
  local log="$1" token="$2"
  grep -oE "(^|[^A-Za-z0-9_])${token}=[0-9]+" "$log" 2>/dev/null | tail -n 1 | sed -E "s/.*${token}=//"
}

# want_from_log TOKEN EXPECTED LOG — 匹配则写期望值，否则写实际值（或 0）并置红。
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

# want_rc TOKEN EXPECTED RC — 直接以退出码为观测值（0/1/...），非期望值置红。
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

run_vitest_file() { # <test-file> <logfile>
  local file="$1" log="$2" rc=0
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "$file" --reporter=verbose ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '✓|×|CONFIRM3693_[A-Z0-9_]+=|Test Files|Tests ' "$log.clean" | tee -a "$BODY" >/dev/null || true
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1 — 二次确认渲染/交互（真实 render/fireEvent）
# ---------------------------------------------------------------------------
run_r1() {
  local log="$WORK/r1.log" rc=0
  run_vitest_file "$SMOKE_3693" "$log" || rc=$?
  want_from_log CONFIRM3693_H5_RENDER_ERRORS 0 "$log.clean"
  want_from_log CONFIRM3693_H5_CONFIRM_CALLS 1 "$log.clean"
  want_from_log CONFIRM3693_H5_MESSAGE_OK 1 "$log.clean"
  want_from_log CONFIRM3693_H5_OPTIONS_OK 1 "$log.clean"
  want_from_log CONFIRM3693_H5_DOUBLE_CLICK_GUARD 1 "$log.clean"
  want_from_log CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST 1 "$log.clean"
  want_from_log CONFIRM3693_H5_CANCEL_KEEPS_FORM 1 "$log.clean"
  want_from_log CONFIRM3693_H5_CONFIRM_POST_ONCE 1 "$log.clean"
  want_from_log CONFIRM3693_H5_DIALOG_ERROR_SAFE 1 "$log.clean"
  want_from_log CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE 1 "$log.clean"
  want_from_log CONFIRM3693_WEAPP_CONFIRM_REQUIRED 1 "$log.clean"
  want_from_log CONFIRM3693_WEAPP_CANCEL_ZERO_POST 1 "$log.clean"
  want_from_log CONFIRM3693_WEAPP_CONFIRM_POST_EMPTY_BODY 1 "$log.clean"
  want_rc CONFIRM3693_VITEST_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R1-confirm-dialog-render.txt"
}

# ---------------------------------------------------------------------------
# r2 — ESLint + 定向 vitest 回归 + fresh H5/weapp 构建 + wxml 探针
# ---------------------------------------------------------------------------
run_r2() {
  local eLog="$WORK/eslint.log" vLog="$WORK/vitest-r2.log" h5Log="$WORK/h5.log" waLog="$WORK/weapp.log"
  local eslint_rc=0 vitest_rc=0 h5_rc=0 weapp_rc=0 noUndef=0 raw=0

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint --no-ignore \
      src/pages/AccountCancel.jsx "$SMOKE_3693" "$SMOKE_3169" "$SMOKE_3614" "$SMOKE_3630" ) > "$eLog" 2>&1 || eslint_rc=$?
  strip_ansi "$eLog" > "$eLog.clean"
  tail -n 12 "$eLog.clean" | sed 's/^/# eslint /' | tee -a "$BODY" >/dev/null || true
  noUndef="$(grep -cE 'no-undef' "$eLog.clean" 2>/dev/null || true)"
  [ -n "$noUndef" ] || noUndef=0
  want_rc CONFIRM3693_ESLINT_EXIT 0 "$eslint_rc"
  want_rc CONFIRM3693_ESLINT_UNDEF 0 "$noUndef"

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "$SMOKE_3693" "$SMOKE_3169" "$SMOKE_3614" "$SMOKE_3630" --reporter=verbose ) > "$vLog" 2>&1 || vitest_rc=$?
  strip_ansi "$vLog" > "$vLog.clean"
  grep -E 'Test Files|Tests |FAIL' "$vLog.clean" | tail -n 10 | sed 's/^/# vitest /' | tee -a "$BODY" >/dev/null || true
  want_rc CONFIRM3693_REGRESSION_VITEST_EXIT 0 "$vitest_rc"

  rm -rf "$REPO/$FM/dist-h5" "$REPO/$FM/dist-weapp" 2>/dev/null || true
  ( cd "$REPO/$FM" && heavy npm run build:h5 ) > "$h5Log" 2>&1 || h5_rc=$?
  strip_ansi "$h5Log" | tail -n 8 | sed 's/^/# h5 /' | tee -a "$BODY" >/dev/null || true
  want_rc CONFIRM3693_H5_BUILD_EXIT 0 "$h5_rc"

  ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$waLog" 2>&1 || weapp_rc=$?
  strip_ansi "$waLog" | tail -n 8 | sed 's/^/# weapp /' | tee -a "$BODY" >/dev/null || true
  want_rc CONFIRM3693_WEAPP_BUILD_EXIT 0 "$weapp_rc"

  if [ -d "$REPO/$FM/dist-weapp" ]; then
    raw="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      --include='*.wxml' "$REPO/$FM/dist-weapp" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
  fi
  [ -n "$raw" ] || raw=0
  want_rc CONFIRM3693_WEAPP_RAW_HTML_COUNT 0 "$raw"
  finish_artifact "$OUT_DIR/R2-lint-build-regression.txt"
}

# ---------------------------------------------------------------------------
# r3 — 四份文档同步与端点注册表（静态断言）
# ---------------------------------------------------------------------------
run_r3() {
  local ui_doc="docs/spec/ui/ui.md"
  local feat_doc="docs/spec/features.md"
  local life_doc="docs/ops/account-lifecycle.md"
  local diff_doc="docs/cases/h5-weapp-differences.md"
  local ui_ok=0 feat_ok=0 life_ok=0 diff_ok=0 no_old=1 ep_ok=0

  if grep -qF '二次确认' "$ui_doc" \
    && grep -qF '确认注销账号' "$ui_doc" \
    && grep -qF '确认注销' "$ui_doc" \
    && grep -qF 'dialog.confirm' "$ui_doc"; then
    ui_ok=1
  fi

  if grep -qF '二次确认' "$feat_doc" \
    && grep -qF '确认注销账号' "$feat_doc" \
    && grep -qF '确认注销' "$feat_doc"; then
    feat_ok=1
  fi

  if grep -qF '#3693' "$life_doc" \
    && grep -qF '二次确认' "$life_doc" \
    && grep -qF '确认注销账号' "$life_doc" \
    && grep -qF '确认注销' "$life_doc"; then
    life_ok=1
  fi

  if grep -qF '| A34 |' "$diff_doc" \
    && grep -qF '二次确认' "$diff_doc" \
    && grep -qF 'dialog.confirm' "$diff_doc" \
    && grep -qF '确认注销账号' "$diff_doc" \
    && grep -qF '确认注销' "$diff_doc"; then
    diff_ok=1
  fi

  local phrase
  for phrase in '点击即确认并提交' '一键提交' '即确认并提交'; do
    if grep -qF "$phrase" "$ui_doc" "$feat_doc" "$life_doc" "$diff_doc" 2>/dev/null; then
      info "OLD_PHRASE_RESIDUE: $phrase"
      no_old=0
    fi
  done

  if ! bash scripts/api-endpoint-check.sh --extract > "$WORK/endpoints.txt" 2>/dev/null; then
    info "WARN: endpoint registry extraction failed"
    : > "$WORK/endpoints.txt"
  fi
  info "registry=$(grep -c . "$WORK/endpoints.txt" || true) endpoints"
  if grep -qx 'POST /api/user/account/cancel' "$WORK/endpoints.txt" \
    && grep -qx 'GET /api/users/me' "$WORK/endpoints.txt"; then
    ep_ok=1
  fi

  want_rc CONFIRM3693_DOC_UI 1 "$ui_ok"
  want_rc CONFIRM3693_DOC_FEATURES 1 "$feat_ok"
  want_rc CONFIRM3693_DOC_LIFECYCLE 1 "$life_ok"
  want_rc CONFIRM3693_DOC_H5WEAPP 1 "$diff_ok"
  want_rc CONFIRM3693_DOC_OLD_DIRECT_REMOVED 1 "$no_old"
  want_rc CONFIRM3693_ENDPOINT_IN_REGISTRY 1 "$ep_ok"
  finish_artifact "$OUT_DIR/R3-docs-sync.txt"
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3; do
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
