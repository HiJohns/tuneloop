#!/usr/bin/env bash
# verify-2963.sh — evidence executor for #2963
# 「购物车条目点击进乐器详情」+「识别码（SN）全文可见」。
#
# Usage: bash scripts/verify-2963.sh r1|r2|r3|r4
#
#   r1  docs/evidence/2963/R1-h5-detail-nav.txt     H5：条目非控件区点击进详情 / 控件区不导航
#   r2  docs/evidence/2963/R2-weapp-detail-nav.txt  weapp：点击映射 /pages-weapp/detail/index
#   r3  docs/evidence/2963/R3-sn-full-text.txt      识别码全文 + 旧形态负例 + #1659 不回退
#   r4  docs/evidence/2963/R4-weapp-artifact-docs.txt
#                                                   weapp 产物锚点 / wxml 原生标签 / 禁区类 / eslint / 文档口径
#
# 约定（Accepted Plan rev 1）：
#   * 每个产物首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=<true|false>`，
#     末行 `# RESULT=PASS|FAIL`，中间只输出 `NAME=VALUE` token（tmp/ 不作证据，
#     原始 vitest/build 日志留在 TMPDIR 由退出清理）。
#   * 证据必须在 fix commit **之后**生成：dirty=true 时判定 FAIL。
#   * 重命令（npm run build:weapp）经 heavy-run.sh 取锁；锁只覆盖单条命令。
#   * node 22 为硬要求（Taro v4 在 node 24 报 module is not defined in ES module scope）。
#   * vitest 子集按 `it` 标题前缀 `R1-`/`R2-`/`R3-` 过滤；子集为空不算通过——
#     每个 mode 断言 token 行数下限（TOKEN_MIN）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="0a3c4fbbc0293c96286024201ea5a675a168e722"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="0a3c4fbbc0293c96286024201ea5a675a168e722"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "Usage: bash scripts/verify-2963.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

OUT_DIR="$ROOT/docs/evidence/2963"
mkdir -p "$OUT_DIR"

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
TEST_FILE="scripts/page-smoke/cart-item-nav-2963.test.jsx"
CART_SRC="$ROOT/frontend-mobile/src/pages/Cart.jsx"

FIX_SHA="$(git rev-parse HEAD)"
FIX_SHORT="$(git rev-parse --short=10 HEAD)"
BUILD_TAG="1.0.${FIX_SHORT}"
DIRTY="false"
if [ -n "$(git status --porcelain --untracked-files=no -- frontend-mobile docs scripts ':(exclude)docs/evidence' 2>/dev/null)" ]; then
  DIRTY="true"
fi

# ---- node 22（Taro v4 / vitest 构建链） -------------------------------------
NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.22.3/bin" "$HOME/.nvm/versions/node/v22.23.5/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done
if [ -z "$NODE_BIN" ]; then
  echo "RISK:no-node-v22" >&2
  exit 3
fi
export PATH="$NODE_BIN:$PATH"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-2963-XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# ---------------------------------------------------------------- helpers
FAILS=0
TOKEN_COUNT=0

# token NAME VALUE — record one asserted token.
token() {
  printf '%s=%s\n' "$1" "$2"
  TOKEN_COUNT=$((TOKEN_COUNT + 1))
}

# token_from NAME EXPECTED FILE — assert an emitted `NAME=EXPECTED` line.
token_from() {
  local name="$1" want="$2" file="$3" got
  got="$(sed -n "s/^${name}=//p" "$file" | tail -1)"
  if [ "$got" = "$want" ]; then
    token "$name" "$got"
  else
    printf '%s=%s\n' "$name" "${got:-MISSING}"
    TOKEN_COUNT=$((TOKEN_COUNT + 1))
    FAILS=$((FAILS + 1))
  fi
}

# token_want NAME ACTUAL EXPECTED — compare an in-script computed value.
token_want() {
  local name="$1" got="$2" want="$3"
  printf '%s=%s\n' "$name" "$got"
  TOKEN_COUNT=$((TOKEN_COUNT + 1))
  [ "$got" = "$want" ] || FAILS=$((FAILS + 1))
}

heavy() {
  if [ -x "$HEAVY" ]; then bash "$HEAVY" -- "$@"; else "$@"; fi
}

emit_header() {
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD_TAG" "$FIX_SHA" "$DIRTY"
}

# vitest_run <title-pattern> <log>
vitest_run() {
  local pattern="$1" log="$2"
  ( cd "$ROOT/frontend-mobile" && npx vitest run --config vitest.config.js "$TEST_FILE" -t "$pattern" ) >"$log" 2>&1
}

run_mode() {
  local mode="$1" artifact="$2" body="$3" min_tokens="$4"
  local body_out="$WORK/$mode.out"
  $body >"$body_out" 2>&1
  {
    emit_header
    grep -E '^[A-Z][A-Z0-9_]*=' "$body_out" 2>/dev/null || true
  } >"$artifact.raw"
  if [ "$TOKEN_COUNT" -lt "$min_tokens" ]; then
    printf 'TOKEN_MIN=0\n'
    FAILS=$((FAILS + 1))
  fi
  if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
    printf '# TOKEN_ROWS=%d FAIL=%d\n' "$TOKEN_COUNT" "$FAILS" >>"$artifact.raw"
    printf '# RESULT=PASS\n' >>"$artifact.raw"
  else
    printf '# TOKEN_ROWS=%d FAIL=%d\n' "$TOKEN_COUNT" "$FAILS" >>"$artifact.raw"
    printf '# RESULT=FAIL\n' >>"$artifact.raw"
  fi
  mv "$artifact.raw" "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  if [ "$FAILS" = "0" ] && [ "$DIRTY" = "false" ]; then
    echo "RESULT: PASS"
    return 0
  fi
  echo "RESULT: FAIL (FAIL=$FAILS dirty=$DIRTY)"
  return 1
}

# ---------------------------------------------------------------- r1: H5 nav
r1() {
  local log="$WORK/r1-vitest.log"
  vitest_run 'R1-' "$log"
  local rc=$?
  token_want VITEST_EXIT "$rc" 0
  token_from H5_SN_NAV '/instrument?id=inst-1' "$log"
  token_from H5_PRICE_NAV '/instrument?id=inst-1' "$log"
  token_from H5_COVER_NAV '/instrument?id=inst-1' "$log"
  token_from H5_RENTED_NAV '/instrument?id=inst-2' "$log"
  token_from H5_CHECKBOX_NO_NAV 1 "$log"
  token_from H5_STEPPER_NO_NAV 1 "$log"
  token_from H5_DELETE_NO_NAV 1 "$log"
  return 0
}

# ---------------------------------------------------------------- r2: weapp nav
r2() {
  local log="$WORK/r2-vitest.log"
  vitest_run 'R2-' "$log"
  local rc=$?
  token_want VITEST_EXIT "$rc" 0
  token_from WEAPP_SN_NAV '/pages-weapp/detail/index?id=inst-1' "$log"
  token_from WEAPP_RENTED_NAV '/pages-weapp/detail/index?id=inst-2' "$log"
  token_from WEAPP_CHECKBOX_NO_NAV 1 "$log"
  return 0
}

# ---------------------------------------------------------------- r3: SN full text
r3() {
  local log="$WORK/r3-vitest.log"
  vitest_run 'R3-' "$log"
  local rc=$?
  token_want VITEST_EXIT "$rc" 0
  token_from SN_FULL_TEXT 1 "$log"
  token_from SN_NO_TRUNCATE 1 "$log"
  token_from SN_WORD_BREAK 'break-all' "$log"
  token_from RENTED_SELECT_DISABLED 1 "$log"
  token_from INVALID_ITEM_NO_NAV 1 "$log"
  token_from NAIVE_TRUNCATE_RED 1 "$log"
  # 静态断言：识别码 Text 不再带 truncate（源码口径与 render 断言互补）。
  if grep -A3 'data-testid="cart-item-sn"' "$CART_SRC" | grep -q 'truncate'; then
    token_want SOURCE_TRUNCATE_REMOVED 0 1
  else
    token_want SOURCE_TRUNCATE_REMOVED 1 1
  fi
  return 0
}

# ---------------------------------------------------------------- r4: artifact + docs
r4() {
  local dist="$ROOT/frontend-mobile/dist-weapp"
  local page="$dist/pages-weapp/cart/index.js"

  # 不复用旧产物：先删干净再构建（脏产物会让 ARTIFACT_* 恒真）。
  rm -rf "$dist"
  ( cd "$ROOT/frontend-mobile" && heavy npm run build:weapp ) >"$WORK/r4-build.log" 2>&1
  local build_rc=$?
  token_want WEAPP_BUILD_EXIT "$build_rc" 0

  local detail_route=0 break_all=0
  if [ -f "$page" ]; then
    grep -q 'pages-weapp/detail/index?id=' "$page" && detail_route=1
    grep -q 'break-all' "$page" && break_all=1
  fi
  token_want ARTIFACT_DETAIL_ROUTE "$detail_route" 1
  token_want ARTIFACT_BREAK_ALL "$break_all" 1

  # weapp 可达路径不得出现原生 HTML 交互/媒体标签（base.wxml 为运行时基座，排除）。
  local native_tag=0
  if [ -d "$dist" ]; then
    native_tag="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$dist" --include='*.wxml' 2>/dev/null \
      | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  fi
  token_want WXML_NATIVE_TAG "$native_tag" 0

  # 本单新增行不得引入 weapp 禁区类（space-x/y、分数类、变体类、透明度类、任意值 [...]）。
  local first_fix base added forbidden=0
  first_fix="${first_fix:-$FIX_FIRST_PIN}"
  if [ -n "$first_fix" ] && git rev-parse --verify "${first_fix}^" >/dev/null 2>&1; then
    base="$(git rev-parse "${first_fix}^")"
  else
    base="$FIX_SHA"
  fi
  added="$WORK/r4-added-classes.txt"
  {
    git diff --unified=0 "$base"..HEAD -- \
      frontend-mobile/src/pages/Cart.jsx "$TEST_FILE" 2>/dev/null \
      | grep '^+' | grep -v '^+++' \
      | grep -oE "className=[\"'][^\"']*[\"']|className: *'[^']*'" \
      | sed -E "s/^className[:=][[:space:]]*[\"']//; s/[\"']$//" | tr ' ' '\n' | sed '/^$/d'
  } >"$added" 2>/dev/null || true
  if [ -s "$added" ]; then
    forbidden="$(grep -cE '^(space-[xy]-.*|(hover|focus|active|first|last|sm|md|lg|xl|2xl):.*|[^ ]*[0-9]/[0-9][^ ]*|[^ ]*\[[^ ]*)$' "$added" 2>/dev/null || true)"
    [ -n "$forbidden" ] || forbidden=0
  fi
  token_want FORBIDDEN_CLASS_ADDED "$forbidden" 0

  # 定向 eslint（error 数必须为 0；warning 不阻塞）。
  local esl_json="$WORK/r4-eslint.json" esl_errors=0
  ( cd "$ROOT/frontend-mobile" && npx eslint --format json src/pages/Cart.jsx "$TEST_FILE" ) >"$esl_json" 2>"$WORK/r4-eslint.err"
  esl_errors="$(node -e 'const fs=require("fs");let n=0;try{const a=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));for(const f of a)n+=f.errorCount||0}catch(e){n=-1}console.log(n)' "$esl_json" 2>/dev/null || echo -1)"
  token_want ESLINT_ERRORS "$esl_errors" 0

  # 文档口径：规格与用例必须与实现同语义（否则只加点击无法兑现「读全码」）。
  local ui="$ROOT/docs/spec/ui/ui.md" cases="$ROOT/docs/cases/cart.md"
  local ui_hits=0 case_hits=0
  grep -q '条目点击进详情' "$ui" && ui_hits=$((ui_hits + 1))
  grep -q '识别码全文' "$ui" && ui_hits=$((ui_hits + 1))
  grep -q '/pages-weapp/detail/index' "$ui" && ui_hits=$((ui_hits + 1))
  token_want UI_DOC_NAV_SPEC "$([ "$ui_hits" = 3 ] && echo 1 || echo 0)" 1

  grep -q '点击条目进入乐器详情' "$cases" && case_hits=$((case_hits + 1))
  grep -q "wordBreak: 'break-all'" "$cases" && case_hits=$((case_hits + 1))
  grep -q 'seq: 4' "$cases" && case_hits=$((case_hits + 1))
  token_want CASE_DOC_NAV_SPEC "$([ "$case_hits" = 3 ] && echo 1 || echo 0)" 1
  return 0
}

case "$MODE" in
  r1) run_mode r1 "$OUT_DIR/R1-h5-detail-nav.txt" r1 8 ;;
  r2) run_mode r2 "$OUT_DIR/R2-weapp-detail-nav.txt" r2 4 ;;
  r3) run_mode r3 "$OUT_DIR/R3-sn-full-text.txt" r3 8 ;;
  r4) run_mode r4 "$OUT_DIR/R4-weapp-artifact-docs.txt" r4 8 ;;
esac
