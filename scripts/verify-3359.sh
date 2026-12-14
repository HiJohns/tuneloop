#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3359.sh — evidence runner for #3359
#   购物车条目：租期步进器移到封面图正下方，单项删除改为条目右上角 ×。
#
# 用法：
#   bash scripts/verify-3359.sh            # 全部四行（r1..r4），推荐用于首次生成
#   bash scripts/verify-3359.sh r1         # jsdom 布局结构/几何/行为（真实 render+fireEvent）
#   bash scripts/verify-3359.sh r2         # weapp 构建产物锚点窗口探针
#   bash scripts/verify-3359.sh r3         # docs/spec/ui/ui.md 规格口径
#   bash scripts/verify-3359.sh r4         # 既有 7 个 cart 冒烟用例回归
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（vitest / npm run build:weapp）经 heavy-run.sh 走 host 锁，锁只包单条命令；
#     锁目录由 heavy-run.sh → lock-dir.sh 解析，禁止把工作目录（或任何仓库路径）作为锁目录
#     传入（那会让 host 单槽按包分裂，并把锁文件写进产品目录）；cwd 由调用方子 shell 切换。
#   * 修前形态一律取自不可变对象（fix commit 的第一父提交），不用当前文件反推；
#     3359 的 fix commit 由 `FIX_COMMIT_PIN` 显式记录（#3433），禁止再用
#     「最新改动该文件的提交」形态推导（后续提交会把 fix/parent 这对引用挪走）。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3359
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
CART_SRC="frontend-mobile/src/pages/Cart.jsx"
CART_SPEC="docs/spec/ui/ui.md"
SMOKE_DIR="frontend-mobile/scripts/page-smoke"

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

# 3359 的 fix commit 是**不可变历史对象**，必须显式记录（#3433）。
# 禁止用「最新改动该文件的提交」反推：后续任何改动该文件的提交都会把 fix/parent
# 这对引用挪走，使 r2（PRE_FIX_HAS_REMOVE_ANCHOR）与 r4（CART_UNCHANGED_FILES）
# 在未回归的产品上恒红（#3373 / 85b29616 实测）。
FIX_COMMIT_PIN="7c7de7bd42604b5671b7385c416715eaeb2696a8"
FIX_COMMIT="${FIX_COMMIT:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }
git show -s --format=%s "$FIX_COMMIT" | grep -qF '(#3359)' \
  || { echo "ERROR: fix commit is not the #3359 fix: $FIX_COMMIT" >&2; exit 2; }
FIX_PARENT="$(git rev-parse "${FIX_COMMIT}^")" \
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

# heavy <timeout> <cmd...> — 单条重命令过 host 锁；锁目录由 heavy-run.sh/lock-dir.sh 解析
# （调用方不再透传），cwd 由调用方子 shell 切换。
heavy() {
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}
# ---------------------------------------------------------------------------
# R1 — jsdom 真实 render + fireEvent：结构 / 几何 / 行为 + 旧布局自证伪
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local out rc
  out="$(cd frontend-mobile && heavy 1800 \
    node_modules/.bin/vitest run --config vitest.config.js \
    scripts/page-smoke/cart-item-layout-3359.test.jsx --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|CART_|VITEST_|Test Files|Tests ' || true
  printf 'VITEST_EXIT_RAW=%s\n' "$rc"

  tok() {
    printf '%s\n' "$out" | grep -oE "(^|[^A-Za-z0-9_])$1=[0-9]+" | tail -1 | sed -E "s/.*$1=//"
  }

  want VITEST_EXIT 0 "$rc"
  want CART_DAYS_BELOW_COVER 1 "$(tok CART_DAYS_BELOW_COVER)"
  want CART_DAYS_NOT_IN_TITLE_ROW 1 "$(tok CART_DAYS_NOT_IN_TITLE_ROW)"
  want CART_TITLE_ROW_TWO_CELLS 1 "$(tok CART_TITLE_ROW_TWO_CELLS)"
  want CART_REMOVE_TOP_RIGHT 1 "$(tok CART_REMOVE_TOP_RIGHT)"
  want CART_REMOVE_GLYPH_X 1 "$(tok CART_REMOVE_GLYPH_X)"
  want CART_REMOVE_HIT_32 32 "$(tok CART_REMOVE_HIT_32)"
  want CART_REMOVE_NO_NAV 1 "$(tok CART_REMOVE_NO_NAV)"
  want CART_REMOVE_CONFIRM_DELETE 1 "$(tok CART_REMOVE_CONFIRM_DELETE)"
  want CART_STEPPER_STILL_WORKS 1 "$(tok CART_STEPPER_STILL_WORKS)"
  want CART_RENTED_ROW_KEEPS_X 1 "$(tok CART_RENTED_ROW_KEEPS_X)"
  want CART_OLD_DELETE_TEXT_GONE 1 "$(tok CART_OLD_DELETE_TEXT_GONE)"
  want CART_OLD_LAYOUT_RED 1 "$(tok CART_OLD_LAYOUT_RED)"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — weapp 构建产物锚点窗口探针（含原生标签 / 禁区类 / 修前自证伪）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local dist="frontend-mobile/dist-weapp"
  rm -rf "$REPO/$dist"

  local build_out rc
  build_out="$(cd frontend-mobile && heavy 1800 npm run build:weapp 2>&1)"
  rc=$?
  printf '%s\n' "$build_out" | tail -20
  want WEAPP_BUILD_EXIT 0 "$rc"

  local anchors files count unique
  if [ -d "$REPO/$dist" ]; then
    files="$(grep -rl --include='*.js' 'cart-item-remove' "$REPO/$dist" 2>/dev/null || true)"
  else
    files=""
  fi
  count="$(printf '%s\n' "$files" | awk 'NF' | wc -l | tr -d ' ')"
  want PRODUCT_ANCHOR_FILES 1 "$count"

  unique="$(printf '%s\n' "$files" | awk 'NF' | head -1)"
  local remove_anchor=0 days_anchor=0 glyph=0
  if [ -n "$unique" ] && [ -f "$unique" ]; then
    remove_anchor=1
    grep -q 'cart-item-days' "$unique" && days_anchor=1
    # 编译产物把 `×` 写成转义序列（\xd7 / \u00d7），窗口内任一形态均视为字形进产物。
    if grep -oE '.{0,260}cart-item-remove.{0,320}' "$unique" \
      | grep -qE '(×|\\xd7|\\u00d7|\\u00D7)'; then
      glyph=1
    fi
  fi
  want PRODUCT_REMOVE_ANCHOR 1 "$remove_anchor"
  want PRODUCT_DAYS_ANCHOR 1 "$days_anchor"
  want PRODUCT_REMOVE_GLYPH 1 "$glyph"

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
  if git show "$FIX_PARENT:$CART_SRC" 2>/dev/null | grep -q 'cart-item-remove'; then
    pre=1
  fi
  want PRE_FIX_HAS_REMOVE_ANCHOR 0 "$pre"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — 规格口径（docs/spec/ui/ui.md §2.7）
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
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
  has '封面图正下方'
  has '右上角'
  has '`×`'
  has '32×32'
  has '22×28'
  has 'border-box'
  has '（#3359'
  has 'H5 与 weapp 同源'
  has '删除确认文案与副作用不变'
  has "确定要删除该乐器吗？"

  if grep -qF '每个乐器项右侧有删除按钮' "$CART_SPEC"; then
    fail "legacy spec sentence still present: 每个乐器项右侧有删除按钮"
    docs_exit=1
  else
    printf 'legacy_sentence=absent\n'
  fi

  want UI_CART_DAYS_UNDER_COVER 1 "$(grep -qF '封面图正下方' "$CART_SPEC" && echo 1 || echo 0)"
  want UI_CART_REMOVE_TOP_RIGHT 1 "$(grep -qF '右上角' "$CART_SPEC" && grep -qF '`×`' "$CART_SPEC" && echo 1 || echo 0)"
  want UI_CART_DELETE_BEHAVIOR_KEPT 1 "$(grep -qF '删除确认文案与副作用不变' "$CART_SPEC" && grep -qF '确定要删除该乐器吗？' "$CART_SPEC" && echo 1 || echo 0)"
  want UI_CART_PARITY 1 "$(grep -qF 'H5 与 weapp 同源' "$CART_SPEC" && echo 1 || echo 0)"
  want DOCS_EXIT 0 "$docs_exit"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — 既有 7 个 cart 冒烟用例回归（6 个逐字未改 + 1 个仅翻转删除选择器）
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local files=(
    "$SMOKE_DIR/cart-checkbox-2616.test.jsx"
    "$SMOKE_DIR/cart-didshow-rented-3109.test.jsx"
    "$SMOKE_DIR/cart-empty-state-3073.test.jsx"
    "$SMOKE_DIR/cart-header-2616.test.jsx"
    "$SMOKE_DIR/cart-item-nav-2963.test.jsx"
    "$SMOKE_DIR/cart-rented-out-label-2735.test.jsx"
    "$SMOKE_DIR/cart-reshow-h5-3109.test.jsx"
  )
  local existing=0 rel
  for rel in "${files[@]}"; do
    [ -f "$REPO/$rel" ] || fail "missing smoke file: $rel"
    [ -f "$REPO/$rel" ] && existing=$((existing + 1))
  done
  want CART_REGRESSION_FILES 7 "$existing"

  local out rc
  out="$(cd frontend-mobile && heavy 1800 \
    node_modules/.bin/vitest run --config vitest.config.js \
    "${files[@]#frontend-mobile/}" --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|Test Files|Tests ' | tail -40
  want CART_REGRESSION_EXIT 0 "$rc"

  # 只允许 cart-item-nav-2963 在本单被改动，其余 6 个逐字不变。
  local changed=0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case " ${files[*]} " in
      *" $rel "*) changed=$((changed + 1)) ;;
    esac
  done <<< "$(git diff --name-only "$FIX_PARENT" "$FIX_COMMIT" -- "$SMOKE_DIR" || true)"
  want CART_UNCHANGED_FILES 6 "$((7 - changed))"

  local flipped=0 nav_file="$SMOKE_DIR/cart-item-nav-2963.test.jsx"
  if [ -f "$REPO/$nav_file" ] \
    && [ "$(grep -cF "deepestByText(container, '删除')" "$nav_file" 2>/dev/null || true)" = "0" ] \
    && grep -qF 'cart-item-remove' "$nav_file"; then
    flipped=1
  fi
  want CART_FLIPPED_DELETE_ASSERT 1 "$flipped"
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

if [ "$MODE" = "all" ]; then
  echo "ERROR: artifacts are written by the contract command's stdout redirect; pass r1|r2|r3|r4" >&2
  exit 2
fi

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
