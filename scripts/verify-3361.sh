#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3361.sh — evidence runner for #3361
#   购物车条目租期步进器：3 位数天数（100–365）单行可读（热区 22 / 值区 34 /
#   nowrap + 像素 lineHeight / overflow hidden）。
#
# 用法：
#   bash scripts/verify-3361.sh r1         # jsdom 渲染/几何/边界/夹紧 + 修前几何自证伪
#   bash scripts/verify-3361.sh r2         # weapp 构建产物锚点窗口探针
#   bash scripts/verify-3361.sh r3         # docs/spec/ui/ui.md 规格口径
#   bash scripts/verify-3361.sh r4         # 既有 9 个 cart 冒烟用例回归 + ESLint + 单实现扫描
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（vitest / npm run build:weapp / eslint）经 heavy-run.sh 走 host 锁，
#     锁只包单条命令。
#   * 修前形态一律取自不可变对象（fix commit 的第一父提交），不用当前文件反推。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3361
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
CART_SRC="frontend-mobile/src/pages/Cart.jsx"
CART_SPEC="docs/spec/ui/ui.md"
SMOKE_DIR="frontend-mobile/scripts/page-smoke"
NEW_TEST="$SMOKE_DIR/cart-days-3digit-3361.test.jsx"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# 代码 fix 提交（不可变历史对象；不依赖 HEAD 是否已含 evidence 提交）。
# #3434: fix commit is an immutable pin；禁止由历史反推。
FIX_COMMIT_PIN="750123f83d87ec7185dc1447d2ca1612a645655e"
FIX_COMMIT="$FIX_COMMIT_PIN"
git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }
FIX_PARENT="$(git rev-parse "${FIX_COMMIT}^" 2>/dev/null)" \
  || { echo "ERROR: fix commit has no parent: $FIX_COMMIT" >&2; exit 2; }

# Node 22（Taro v4 在 Node 24 下报 `module is not defined`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand" && break
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node not found" >&2; exit 2; }
NODE_DIR="$(dirname "$NODE_BIN")"
export PATH="$NODE_DIR:$PATH"
NODE_VERSION="$("$NODE_BIN" -v 2>/dev/null)"

# 只包单条命令的 host 锁；锁目录走默认 $HOME/.local/state/opencode/locks
# （传 --dir 会把 lock/events 文件写进仓库工作树，污染 git status）。
heavy() { # heavy <timeout> <dir> <cmd...>
  local tmo="$1"
  shift 2
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

# ---------------------------------------------------------------------------
# R1 — jsdom 真实 render + fireEvent：3 位数渲染 / 几何 / 边界 / 夹紧 / 自证伪
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\n' "$NODE_VERSION"
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local out rc
  out="$(cd frontend-mobile && heavy 1800 "$REPO/frontend-mobile" \
    node_modules/.bin/vitest run --config vitest.config.js \
    "scripts/page-smoke/cart-days-3digit-3361.test.jsx" --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|CART_|VITEST_|Test Files|Tests ' || true
  printf 'VITEST_EXIT_RAW=%s\n' "$rc"

  tok() {
    printf '%s\n' "$out" | grep -oE "(^|[^A-Za-z0-9_])$1=[0-9]+" | tail -1 | sed -E "s/.*$1=//"
  }

  want VITEST_EXIT 0 "$rc"
  want CART_365_RENDERS 1 "$(tok CART_365_RENDERS)"
  want CART_ZONE_W 22 "$(tok CART_ZONE_W)"
  want CART_VALUE_AREA_PX 34 "$(tok CART_VALUE_AREA_PX)"
  want CART_BOX_HEIGHT 30 "$(tok CART_BOX_HEIGHT)"
  want CART_365_NOWRAP 1 "$(tok CART_365_NOWRAP)"
  want CART_VALUE_OVERFLOW_HIDDEN 1 "$(tok CART_VALUE_OVERFLOW_HIDDEN)"
  want CART_365_FITS 1 "$(tok CART_365_FITS)"
  want CART_ALL_DAYS_FIT 1 "$(tok CART_ALL_DAYS_FIT)"
  want CART_BOUNDARY_100 1 "$(tok CART_BOUNDARY_100)"
  want CART_CLAMP_365 1 "$(tok CART_CLAMP_365)"
  want CART_PREFIX_GEOMETRY_RED 1 "$(tok CART_PREFIX_GEOMETRY_RED)"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — weapp 构建产物锚点窗口探针（含原生标签 / 禁区类 / 修前自证伪）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\n' "$NODE_VERSION"
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local dist="frontend-mobile/dist-weapp"
  rm -rf "$REPO/$dist"

  local build_out rc
  build_out="$(cd frontend-mobile && heavy 1800 "$REPO/frontend-mobile" npm run build:weapp 2>&1)"
  rc=$?
  printf '%s\n' "$build_out" | tail -20
  want WEAPP_BUILD_EXIT 0 "$rc"

  local files count unique
  if [ -d "$REPO/$dist" ]; then
    files="$(grep -rl --include='*.js' 'cart-item-days' "$REPO/$dist" 2>/dev/null || true)"
  else
    files=""
  fi
  count="$(printf '%s\n' "$files" | awk 'NF' | wc -l | tr -d ' ')"
  want PRODUCT_ANCHOR_FILES 1 "$count"

  unique="$(printf '%s\n' "$files" | awk 'NF' | head -1)"
  local nowrap=0 zone22=0
  if [ -n "$unique" ] && [ -f "$unique" ]; then
    if grep -oE '.{0,320}cart-days-value.{0,320}' "$unique" | grep -q 'nowrap'; then
      nowrap=1
    fi
    if grep -oE '.{0,200}cart-days-minus.{0,320}' "$unique" | grep -oE 'width:\s*22([^0-9]|$)' | head -1 | grep -q '22'; then
      zone22=1
    fi
  fi
  want PRODUCT_3DIGIT_NOWRAP 1 "$nowrap"
  want PRODUCT_ZONE_WIDTH_22 1 "$zone22"

  local native=0
  if [ -d "$REPO/$dist" ]; then
    native="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      --include='*.wxml' "$REPO/$dist" 2>/dev/null | grep -v '/base\.wxml$' | wc -l | tr -d ' ')"
  fi
  [ -n "$native" ] || native=0
  want NATIVE_HTML_TAGS 0 "$native"

  # 禁区类：只扫本单 diff 的新增行里 className 的字面 token。
  local added tokens forbidden=0
  added="$(git diff "$FIX_PARENT" "$FIX_COMMIT" -- "$CART_SRC" | grep '^+' | grep -v '^+++' || true)"
  tokens="$(printf '%s\n' "$added" \
    | grep -oE "className=(\"[^\"]*\"|'[^']*')" \
    | sed -E "s/^className=//; s/^\"//; s/\"$//; s/^'//; s/'$//" \
    | tr ' ' '\n' || true)"
  if [ -n "$tokens" ]; then
    forbidden="$(printf '%s\n' "$tokens" | grep -cE \
      '^(space-[xy]-|[a-z]+:|-?[a-z]+-\[|.*\[.*|.*\/[0-9]+$)' || true)"
  fi
  [ -n "$forbidden" ] || forbidden=0
  want FORBIDDEN_CLASS_ADDED 0 "$forbidden"

  local pre=0
  if git show "$FIX_PARENT:$CART_SRC" 2>/dev/null \
    | grep -oE '.{0,400}cart-days-value.{0,120}' | grep -q 'nowrap'; then
    pre=1
  fi
  want PRE_FIX_HAS_NOWRAP 0 "$pre"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — 规格口径（docs/spec/ui/ui.md §2.7）
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\n' "$NODE_VERSION"
  printf 'spec=%s\n' "$CART_SPEC"

  local docs_exit=0

  has() {
    if grep -qF -- "$1" "$CART_SPEC"; then
      printf 'doc_has=%s\n' "$1"
    else
      fail "doc missing: $1"
      docs_exit=1
    fi
  }
  has '22×28'
  has '值区'
  has '34'
  has 'nowrap'
  has "lineHeight: '28px'"
  has '100–365'
  has '1..365'
  has 'H5 与 weapp 同源'
  has '封面图正下方'

  if grep -qF '26×28' "$CART_SPEC"; then
    fail 'stale spec still present: 26×28'
    docs_exit=1
  else
    printf 'legacy_zone=absent\n'
  fi

  local zone22 value34 single range parity
  zone22="$(grep -qF '22×28' "$CART_SPEC" && echo 1 || echo 0)"
  value34="$(grep -qF '34px' "$CART_SPEC" && grep -qF '值区' "$CART_SPEC" && echo 1 || echo 0)"
  single="$(grep -qF 'nowrap' "$CART_SPEC" && grep -qF "lineHeight: '28px'" "$CART_SPEC" && grep -qF '单行' "$CART_SPEC" && echo 1 || echo 0)"
  range="$(grep -qF '100–365' "$CART_SPEC" && grep -qF '1..365' "$CART_SPEC" && echo 1 || echo 0)"
  parity="$(grep -qF 'H5 与 weapp 同源' "$CART_SPEC" && echo 1 || echo 0)"
  want UI_CART_ZONE_22 1 "$zone22"
  want UI_CART_VALUE_AREA_34 1 "$value34"
  want UI_CART_3DIGIT_SINGLE_LINE 1 "$single"
  want UI_CART_RANGE_365 1 "$range"
  want UI_CART_PARITY 1 "$parity"
  want DOCS_EXIT 0 "$docs_exit"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — 既有 9 个 cart 冒烟用例回归（逐字不改）+ Cart.jsx ESLint + 单实现扫描
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\n' "$NODE_VERSION"
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local files=(
    "$SMOKE_DIR/cart-checkbox-2616.test.jsx"
    "$SMOKE_DIR/cart-didshow-rented-3109.test.jsx"
    "$SMOKE_DIR/cart-empty-state-3073.test.jsx"
    "$SMOKE_DIR/cart-header-2616.test.jsx"
    "$SMOKE_DIR/cart-item-layout-3359.test.jsx"
    "$SMOKE_DIR/cart-item-nav-2963.test.jsx"
    "$SMOKE_DIR/cart-rented-out-label-2735.test.jsx"
    "$SMOKE_DIR/cart-reshow-h5-3109.test.jsx"
    "$SMOKE_DIR/staff-cart-2962.test.jsx"
  )
  local existing=0 rel
  for rel in "${files[@]}"; do
    if [ -f "$REPO/$rel" ]; then
      existing=$((existing + 1))
    else
      fail "missing smoke file: $rel"
    fi
  done
  want CART_REGRESSION_FILES 9 "$existing"

  local out rc
  out="$(cd frontend-mobile && heavy 1800 "$REPO/frontend-mobile" \
    node_modules/.bin/vitest run --config vitest.config.js \
    "${files[@]#frontend-mobile/}" --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|Test Files|Tests ' | tail -40
  want CART_REGRESSION_EXIT 0 "$rc"

  # 既有 9 个 cart 用例必须逐字不改（本单只新增独立用例文件）。
  local changed=0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case " ${files[*]} " in
      *" $rel "*) changed=$((changed + 1)) ;;
    esac
  done <<< "$(git diff --name-only "$FIX_PARENT" "$FIX_COMMIT" -- "$SMOKE_DIR" || true)"
  want CART_UNCHANGED_FILES 9 "$((9 - changed))"

  # ESLint 只跑产品文件（eslint.config.mjs 的 ignores 含 **/*.test.jsx）。
  local lint_out lint_rc undef
  lint_out="$(cd frontend-mobile && heavy 600 "$REPO/frontend-mobile" \
    node_modules/.bin/eslint src/pages/Cart.jsx 2>&1)"
  lint_rc=$?
  undef="$(printf '%s\n' "$lint_out" | grep -cE 'no-undef' || true)"
  printf '%s\n' "$lint_out" | tail -10 || true
  printf 'ESLINT_NO_UNDEF=%s\n' "${undef:-0}"
  [ "${undef:-0}" = "0" ] || fail "eslint no-undef=$undef"
  want ESLINT_EXIT 0 "$lint_rc"

  # 单实现扫描：步进器锚点只存在于一个产品文件（无 pages-weapp 副本）。
  local sites
  sites="$(git grep -l 'cart-item-days' -- frontend-mobile/src 2>/dev/null | wc -l | tr -d ' ')"
  want FIXED_STEPPER_SITES 1 "$sites"
  return 0
}

run_mode() {
  case "$1" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
  esac
}

run_mode "$MODE"
MODE_RC=$?

RECON="$WORK/reconcile.txt"
bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --issue "$ISSUE" --verify >"$RECON" 2>&1
RECON_RC=$?
cat "$RECON"

if [ "$MODE_RC" != "0" ] || [ "$RECON_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  verify_lib_result fail
  exit 1
fi
verify_lib_result pass
exit 0
