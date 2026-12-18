#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3612.sh — evidence runner for #3612
#   注销账号入口从协议页（Setting）迁移至会员中心（MembershipCenter）：
#   H5 + weapp 可达性、协议页纯协议列表、确认页/滚动契约回归、构建与文档口径。
#
# 用法：
#   bash scripts/verify-3612.sh r1   # 会员中心入口 + Setting 无入口（H5/weapp + 负例，render/fireEvent）
#   bash scripts/verify-3612.sh r2   # #3169 确认页/入口回归 + #3377 会员中心滚动契约回归
#   bash scripts/verify-3612.sh r3   # ESLint + fresh H5/weapp 构建 + wxml 原生标签探针 + bundle
#   bash scripts/verify-3612.sh r4   # 核心文档口径静态断言
#   bash scripts/verify-3612.sh all  # 依次跑 r1..r4 两遍（第一遍落产物，第二遍对账）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 provenance（同 verify_lib_provenance 格式，
#     dirty 统计排除 docs/evidence/3612 与 tmp），末行 RESULT: PASS|FAIL 由合同对账决定。
#   * 重命令（vitest / eslint / npm run build:*）逐条经 heavy-run.sh --scope host；
#     不跑全量测试套件（P20）。Node 22（Taro v4 在 Node 24 下 `module is not defined`）。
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

ISSUE=3612
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
SMOKE_3612="scripts/page-smoke/account-cancel-entry-3612.test.jsx"
SMOKE_3169="scripts/page-smoke/account-cancel-3169.test.jsx"
SMOKE_3377="scripts/page-smoke/h5-scroll-contract-3377.test.jsx"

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

# 生成证据本身会重写 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计产品代码改动。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

# 与 verify_lib_provenance 同格式（# build=... # commit=... # dirty=...），dirty 排除证据目录与 tmp。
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

run_vitest_cmd() { # <test files...> <logfile> [extra vitest args...]
  local log="${@: -1}"
  local rest=("${@:1:$#-1}")
  local rc=0
  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "${rest[@]}" --reporter=verbose ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '✓|×|[A-Z0-9_]+=[0-9]+|Test Files|Tests ' "$log.clean" | tee -a "$BODY" >/dev/null || true
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1 — 会员中心入口 + Setting 无入口（H5/weapp + 负例）
# ---------------------------------------------------------------------------
run_r1() {
  local log="$WORK/r1.log" rc=0
  run_vitest_cmd "$SMOKE_3612" -t "AC3612" "$log" || rc=$?
  want_from_log H5_MEMBERSHIP_ENTRY 1 "$log.clean"
  want_from_log H5_MEMBERSHIP_NAV 1 "$log.clean"
  want_from_log H5_SETTING_NO_ENTRY 1 "$log.clean"
  want_from_log WEAPP_MEMBERSHIP_ROUTE 1 "$log.clean"
  want_from_log WEAPP_MEMBERSHIP_NAV 1 "$log.clean"
  want_from_log R1_NEGATIVE_RED 1 "$log.clean"
  want_rc R1_VITEST_EXIT 0 "$rc"
  finish_artifact "$OUT_DIR/R1-entry-migration.txt"
}

# ---------------------------------------------------------------------------
# r2 — 既有 #3169 回归 + #3377 会员中心滚动契约回归
# ---------------------------------------------------------------------------
run_r2() {
  local log1="$WORK/r2-3169.log" log2="$WORK/r2-3377.log"
  local rc1=0 rc2=0 combined
  run_vitest_cmd "$SMOKE_3169" "$log1" || rc1=$?
  run_vitest_cmd "$SMOKE_3377" -t "#3377-MEMBERSHIP" "$log2" || rc2=$?
  combined=0
  if [ "$rc1" != "0" ] || [ "$rc2" != "0" ]; then combined=1; fi
  want_rc LEGACY_ACCOUNT_CANCEL_EXIT 0 "$rc1"
  want_rc MEMBERSHIP_SCROLL_EXIT 0 "$rc2"
  want_rc MOBILE_REGRESSION_EXIT 0 "$combined"
  finish_artifact "$OUT_DIR/R2-regression-render.txt"
}

# ---------------------------------------------------------------------------
# r3 — ESLint + fresh H5/weapp 构建 + wxml 原生标签探针 + bundle 存在性
# ---------------------------------------------------------------------------
run_r3() {
  local eLog="$WORK/eslint.log" h5Log="$WORK/h5.log" waLog="$WORK/weapp.log"
  local eslint_rc=0 h5_rc=0 weapp_rc=0 noUndef=0 raw=0 mem_bundle=0 cancel_bundle=0

  ( cd "$REPO/$FM" && heavy ./node_modules/.bin/eslint --no-ignore \
      src/pages/MembershipCenter.jsx \
      src/pages/Setting.jsx \
      src/platform/navigation.js \
      "$SMOKE_3612" \
      "$SMOKE_3169" ) > "$eLog" 2>&1 || eslint_rc=$?
  strip_ansi "$eLog" > "$eLog.clean"
  tail -n 12 "$eLog.clean" | sed 's/^/# eslint /' | tee -a "$BODY" >/dev/null || true
  noUndef="$(grep -cE 'no-undef' "$eLog.clean" 2>/dev/null || true)"
  [ -n "$noUndef" ] || noUndef=0
  want_rc MOBILE_ESLINT_EXIT 0 "$eslint_rc"
  want_rc MOBILE_ESLINT_UNDEF 0 "$noUndef"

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
    [ -f "$REPO/$FM/dist-weapp/pages-weapp/membership/index.js" ] && mem_bundle=1
    [ -f "$REPO/$FM/dist-weapp/pages-weapp/account-cancel/index.js" ] && cancel_bundle=1
  fi
  [ -n "$raw" ] || raw=0
  want_rc WEAPP_RAW_HTML_COUNT 0 "$raw"
  want_rc WEAPP_MEMBERSHIP_BUNDLE 1 "$mem_bundle"
  want_rc WEAPP_ACCOUNT_CANCEL_BUNDLE 1 "$cancel_bundle"
  finish_artifact "$OUT_DIR/R3-build-eslint.txt"
}

# ---------------------------------------------------------------------------
# r4 — 核心文档口径静态断言
# ---------------------------------------------------------------------------
run_r4() {
  local ui_doc="docs/spec/ui/ui.md"
  local profile_doc="docs/cases/profile.md"
  local membership_doc="docs/cases/membership.md"
  local ui_entry=1 ui_removed=1 profile_entry=1 membership_entry=1

  grep -Fq '### 2.26 我的 → 会员中心 → 注销账号' "$ui_doc" || ui_entry=0
  grep -Fq '**入口**：我的 → 会员中心（`/membership`；weapp `pages-weapp/membership/index`）' "$ui_doc" || ui_entry=0
  grep -Fq '注销账号危险入口（#3612）' "$ui_doc" || ui_entry=0
  if grep -Fq '我的 → 设置 → 注销账号' "$ui_doc"; then ui_entry=0; fi

  grep -Fq '协议页不再提供注销入口' "$ui_doc" || ui_removed=0
  if grep -Fq '**入口**：我的 → 设置（`/setting`）' "$ui_doc"; then ui_removed=0; fi

  grep -Fq '我的 → 会员中心 → 注销账号' "$profile_doc" || profile_entry=0
  grep -Fq '`/account-cancel`（H5）/ `pages-weapp/account-cancel/index`（weapp）' "$profile_doc" || profile_entry=0
  grep -Fq '平台规则页 `/setting` 不再提供注销入口' "$profile_doc" || profile_entry=0

  grep -Fq '注销账号入口（#3612）：会员中心 → 注销账号' "$membership_doc" || membership_entry=0
  grep -Fq 'H5 `/account-cancel` / weapp `pages-weapp/account-cancel/index`' "$membership_doc" || membership_entry=0
  grep -Fq '平台规则页不提供' "$membership_doc" || membership_entry=0

  want_rc DOC_UI_ENTRY 1 "$ui_entry"
  want_rc DOC_UI_SETTING_REMOVED 1 "$ui_removed"
  want_rc DOC_PROFILE_ENTRY 1 "$profile_entry"
  want_rc DOC_MEMBERSHIP_ENTRY 1 "$membership_entry"
  finish_artifact "$OUT_DIR/R4-docs.txt"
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
