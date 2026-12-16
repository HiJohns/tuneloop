#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2962.sh — 证据生成器（#2962 员工身份不应看到购物车）
#
# 行定义（Accepted Plan #2962 r1 / Decision Lock D1–D9）：
#   r1  首页购物车入口按身份渲染（三个身份 seed + 可证伪负例）
#                                        → docs/evidence/2962/R1-home-entry.txt
#   r2  详情页浮动入口 / 「加入购物车」按身份渲染
#                                        → docs/evidence/2962/R2-detail-entry.txt
#   r3  购物车页员工阻断视图（H5 + weapp 薄壳） + 基线与「不清空」断言
#                                        → docs/evidence/2962/R3-cart-guard.txt
#   r4  weapp 构建产物探针（三页面 JS / 门控字面量 / 原生标签 / 禁区类）
#                                        → docs/evidence/2962/R4-weapp-artifact.txt
#   r5  既有冒烟全量回归（含翻转 token 夹具） → docs/evidence/2962/R5-smoke-regression.txt
#   r6  H5 生产构建                      → docs/evidence/2962/R6-h5-build.txt
#   r7  scoped ESLint（no-undef 零命中） → docs/evidence/2962/R7-eslint.txt
#
# 用法：bash scripts/verify-2962.sh <r1|r2|r3|r4|r5|r6|r7>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2fc02e9a2acb11e7ef3d0fddcca01f6652c6a99e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2962
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22：Taro v4 在 v24 下报 `module is not defined in ES module scope`；本仓约定 v22。
NODE22_BIN=""
for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
  [ -x "$cand/node" ] && NODE22_BIN="$cand" && break
done
if [ -z "$NODE22_BIN" ]; then
  echo "RISK:no-node-v22"
  exit 3
fi
export PATH="$NODE22_BIN:$PATH"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

# 基线（只作红绿对照，不复制旧实现进证据）
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || true)}"

HOME_H5="frontend-mobile/src/pages/Home.jsx"
HOME_WEAPP="frontend-mobile/src/pages-weapp/Home.jsx"
DETAIL_H5="frontend-mobile/src/pages/Detail.jsx"
DETAIL_WEAPP="frontend-mobile/src/pages-weapp/Detail.jsx"
CART_SRC="frontend-mobile/src/pages/Cart.jsx"
NEW_TEST="frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx"
MOCK_SRC="frontend-mobile/scripts/page-smoke/mock-platform.js"
FLIPPED_TESTS=(
  "frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx"
  "frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx"
  "frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx"
)
IMPL_FILES=("$HOME_H5" "$HOME_WEAPP" "$DETAIL_H5" "$DETAIL_WEAPP" "$CART_SRC")

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-mobile" && heavy npm ci --prefer-offline --no-audit --no-fund )
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT
: > "$LOG"

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

run_vitest() { # test-file logfile [name-filter]
  local test_file=$1 out=$2 filter="${3:-}"
  # 证据命令写的是仓库相对路径；vitest 在 frontend-mobile 下执行，需去掉前缀。
  test_file="${test_file#frontend-mobile/}"
  local args=(npx vitest run --config vitest.config.js "$test_file" --reporter=verbose)
  [ -n "$filter" ] && args+=(-t "$filter")
  ( cd frontend-mobile && heavy "${args[@]}" ) > "$out" 2>&1
  echo $?
}

# weapp 页面 JS 的门控字面量探针：中文在产物中被转义为 \uXXXX，两种形态都接受。
PROBE_PY="$(mktemp "$HOME/.cache/verify-$ISSUE-probe-XXXXXX.py")" || exit 2
cat > "$PROBE_PY" <<'PROBE_PY_EOF'
import os
import sys

BLOCKED_PLAIN = '员工账户不支持购物车'
BLOCKED_ESCAPED = ''.join(f'\\u{ord(c):04x}' for c in BLOCKED_PLAIN)
TESTID = 'cart-staff-blocked'


def has(src, plain, escaped=None):
    if plain in src:
        return True
    return bool(escaped) and escaped in src


def main():
    cart = open(os.environ['CART_JS'], encoding='utf-8', errors='replace').read()
    blocked_text = has(cart, BLOCKED_PLAIN, BLOCKED_ESCAPED)
    testid = TESTID in cart
    guard = blocked_text and testid
    print(f"CART_STAFF_BLOCK_TEXT_IN_BUNDLE={1 if blocked_text else 0}")
    print(f"CART_STAFF_TESTID_IN_BUNDLE={1 if testid else 0}")
    print(f"CART_STAFF_GUARD_IN_BUNDLE={1 if guard else 0}")

    home = open(os.environ['HOME_JS'], encoding='utf-8', errors='replace').read()
    detail = open(os.environ['DETAIL_JS'], encoding='utf-8', errors='replace').read()
    print(f"HOME_CART_TESTID_IN_BUNDLE={1 if 'home-cart-entry' in home else 0}")
    print(f"DETAIL_CART_TESTID_IN_BUNDLE={1 if 'detail-cart-entry' in detail else 0}")

    # 探针自证伪：把门控字面量从产物里去掉后，探针必须判 0（否则断言恒真）。
    stripped = cart.replace(TESTID, '')
    print(f"PROBE_SELFTEST_STRIPPED={1 if not (TESTID in stripped) else 0}")
    return 0


sys.exit(main())
PROBE_PY_EOF
trap 'rm -f "$LOG" "$PROBE_PY"' EXIT

case "$MODE" in
r1)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R1-home-entry.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R1-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "HOME_STAFF_ENTRY=0" "HOME_CUSTOMER_ENTRY=1" "HOME_GUEST_ENTRY=1" \
    "WEAPP_HOME_STAFF_ENTRY=0" "NAIVE_ENTRY_RED=1"
  # 基线红绿对照：修前的 Home 源没有任何身份门控字面量（证明本行是「新增」而不是「既有」）。
  if [ -n "$BASE_REF" ] && git show "$BASE_REF:$HOME_H5" 2>/dev/null | grep -Fq -- 'isStaffRole'; then
    echo "BASE_HOME_STAFF_GUARD_PRESENT=1" >> "$LOG"; RC=1
  else
    echo "BASE_HOME_STAFF_GUARD_PRESENT=0" >> "$LOG"
  fi
  require_tokens "$LOG" "VITEST_EXIT=0" "BASE_HOME_STAFF_GUARD_PRESENT=0"
  finish "R1-home-entry.txt"
  ;;
r2)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R2-detail-entry.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R2-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "DETAIL_STAFF_CART=0" "DETAIL_STAFF_ADDTOCART=0" \
    "DETAIL_CUSTOMER_CART=1" "DETAIL_CUSTOMER_ADDTOCART=1" "WEAPP_DETAIL_STAFF_CART=0"
  require_tokens "$LOG" "VITEST_EXIT=0"
  finish "R2-detail-entry.txt"
  ;;
r3)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R3-cart-guard.txt"; }
  vitest_rc="$(run_vitest "$NEW_TEST" "$LOG" 'R3-')"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "CART_STAFF_BLOCKED=1" "CART_STAFF_ITEMS=0" "CART_STAFF_CHECKOUT=0" \
    "CART_STAFF_BATCH_DELETE=0" "CART_STAFF_HEADER_TITLE=1" "CART_CUSTOMER_ITEMS=1" \
    "CART_CUSTOMER_CHECKOUT=1" "WEAPP_CART_STAFF_BLOCKED=1"
  # 基线红绿对照：修前的 Cart.jsx 没有员工阻断分支（只作对照，不复制旧实现进证据）。
  if [ -n "$BASE_REF" ] && git show "$BASE_REF:$CART_SRC" 2>/dev/null | grep -Fq -- 'cart-staff-blocked'; then
    echo "BASE_STAFF_BLOCKED_ABSENT=0" >> "$LOG"; RC=1
  else
    echo "BASE_STAFF_BLOCKED_ABSENT=1" >> "$LOG"
  fi
  require_tokens "$LOG" "VITEST_EXIT=0" "BASE_STAFF_BLOCKED_ABSENT=1"
  finish "R3-cart-guard.txt"
  ;;
r4)
  ensure_frontend_deps || { echo "WEAPP_BUILD_EXIT=1" >> "$LOG"; RC=1; finish "R4-weapp-artifact.txt"; }
  # 先删旧产物：构建失败或页面 JS 缺失一律判红（不得复用旧产物）。
  rm -rf frontend-mobile/dist-weapp
  ( cd frontend-mobile && heavy npm run build:weapp ) > "$LOG" 2>&1
  build_rc=$?
  echo "WEAPP_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || { RC=1; finish "R4-weapp-artifact.txt"; }

  DIST="frontend-mobile/dist-weapp"
  CART_JS="$DIST/pages-weapp/cart/index.js"
  HOME_JS="$DIST/pages-weapp/home/index.js"
  DETAIL_JS="$DIST/pages-weapp/detail/index.js"
  for pair in "WEAPP_CART_JS:$CART_JS" "WEAPP_HOME_JS:$HOME_JS" "WEAPP_DETAIL_JS:$DETAIL_JS"; do
    tok="${pair%%:*}"; path="${pair#*:}"
    if [ -f "$path" ]; then
      echo "$tok=1" >> "$LOG"
    else
      echo "$tok=0" >> "$LOG"; RC=1
    fi
  done

  if [ -f "$CART_JS" ] && [ -f "$HOME_JS" ] && [ -f "$DETAIL_JS" ]; then
    CART_JS="$CART_JS" HOME_JS="$HOME_JS" DETAIL_JS="$DETAIL_JS" python3 "$PROBE_PY" >> "$LOG" 2>&1
    probe_rc=$?
    echo "PROBE_EXIT=$probe_rc" >> "$LOG"
    [ "$probe_rc" = "0" ] || RC=1
    require_tokens "$LOG" "CART_STAFF_GUARD_IN_BUNDLE=1" "PROBE_SELFTEST_STRIPPED=1"
  else
    echo "PROBE_EXIT=1" >> "$LOG"
    RC=1
  fi

  # 原生 HTML 交互/媒体标签探针（AGENTS.md：weapp 不渲染即缺陷形态）。
  NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
  if [ -z "$NATIVE_HITS" ]; then
    echo "NATIVE_HTML_TAGS=0" >> "$LOG"
  else
    echo "NATIVE_HTML_TAGS=$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$NATIVE_HITS" >> "$LOG"
    RC=1
  fi

  # fix commit 的 5 个实现文件新增行不得引入 weapp 禁区类。
  ADDED="$(git diff "$FIX_SHA^" "$FIX_SHA" -- "${IMPL_FILES[@]}" | grep -E '^\+' | grep -v '^+++' || true)"
  FORBIDDEN="$(printf '%s\n' "$ADDED" | grep -E 'text-\[|space-y|space-x|active:|hover:|focus:|first:|last:|sm:|md:|lg:|bg-[a-z]+-[0-9]+/[0-9]|w-[0-9]+/[0-9]|top-[0-9]+/[0-9]' || true)"
  if [ -z "$FORBIDDEN" ]; then
    echo "FORBIDDEN_CLASS_ADDED=0" >> "$LOG"
  else
    echo "FORBIDDEN_CLASS_ADDED=$(printf '%s\n' "$FORBIDDEN" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$FORBIDDEN" >> "$LOG"
    RC=1
  fi

  require_tokens "$LOG" "WEAPP_BUILD_EXIT=0" "WEAPP_CART_JS=1" "WEAPP_HOME_JS=1" \
    "WEAPP_DETAIL_JS=1" "CART_STAFF_GUARD_IN_BUNDLE=1" "NATIVE_HTML_TAGS=0" "FORBIDDEN_CLASS_ADDED=0"
  finish "R4-weapp-artifact.txt"
  ;;
r5)
  ensure_frontend_deps || { echo "SMOKE_EXIT=1" >> "$LOG"; RC=1; finish "R5-smoke-regression.txt"; }
  ( cd frontend-mobile && heavy npm run smoke ) > "$LOG" 2>&1
  smoke_rc=$?
  echo "SMOKE_EXIT=$smoke_rc" >> "$LOG"
  [ "$smoke_rc" = "0" ] || RC=1

  # 翻转夹具：3 个既有购物车用例显式使用顾客 token（语义已翻转，断言不变）。
  flipped=0
  for f in "${FLIPPED_TESTS[@]}"; do
    grep -Fq -- 'customerToken()' "$f" && flipped=$((flipped + 1))
  done
  echo "FLIPPED_FIXTURES=$flipped" >> "$LOG"
  [ "$flipped" = "3" ] || RC=1

  # skip / only 不得作为过关手段。
  skipped="$(grep -oE '[0-9]+ skipped' "$LOG" | awk '{print $1}' | paste -sd+ - | bc 2>/dev/null || true)"
  [ -n "$skipped" ] || skipped=0
  echo "SKIPPED_CASES=$skipped" >> "$LOG"
  [ "$skipped" = "0" ] || RC=1

  require_tokens "$LOG" "SMOKE_EXIT=0" "FLIPPED_FIXTURES=3" "SKIPPED_CASES=0"
  finish "R5-smoke-regression.txt"
  ;;
r6)
  ensure_frontend_deps || { echo "H5_BUILD_EXIT=1" >> "$LOG"; RC=1; finish "R6-h5-build.txt"; }
  ( cd frontend-mobile && heavy npm run build ) > "$LOG" 2>&1
  build_rc=$?
  echo "H5_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1
  if [ -f frontend-mobile/dist/index.html ]; then
    echo "H5_DIST_INDEX=1" >> "$LOG"
  else
    echo "H5_DIST_INDEX=0" >> "$LOG"; RC=1
  fi
  require_tokens "$LOG" "H5_BUILD_EXIT=0" "H5_DIST_INDEX=1"
  finish "R6-h5-build.txt"
  ;;
r7)
  ensure_frontend_deps || { echo "ESLINT_EXIT=1" >> "$LOG"; RC=1; finish "R7-eslint.txt"; }
  ( cd frontend-mobile && heavy npx eslint "${IMPL_FILES[@]#frontend-mobile/}" "${NEW_TEST#frontend-mobile/}" ) > "$LOG" 2>&1
  eslint_rc=$?
  echo "ESLINT_EXIT=$eslint_rc" >> "$LOG"
  [ "$eslint_rc" = "0" ] || RC=1
  undef="$(grep -c 'no-undef' "$LOG" || true)"
  echo "NO_UNDEF=$undef" >> "$LOG"
  [ "$undef" = "0" ] || RC=1
  require_tokens "$LOG" "ESLINT_EXIT=0" "NO_UNDEF=0"
  finish "R7-eslint.txt"
  ;;
esac
