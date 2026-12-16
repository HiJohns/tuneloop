#!/usr/bin/env bash
# verify-2967.sh — evidence executor for #2967
# 「乐器详情页『识别码』全文可读」（H5 + weapp）+ 文档口径对齐。
#
# Usage: bash scripts/verify-2967.sh r1|r2|r3|r4
#
#   r1  docs/evidence/2967/R1-h5-sn-fulltext.txt   H5：识别码全文 / 无 truncate / 可换行 / #1842 不回退 / 旧形态负例
#   r2  docs/evidence/2967/R2-weapp-sn-fulltext.txt weapp：识别码全文 + 标题省略保留
#   r3  docs/evidence/2967/R3-docs.txt            文档口径（ui.md §2.8 信息卡展示 / cart.md C-01 seq 4 + #2967 小节）
#   r4  docs/evidence/2967/R4-smoke-artifact.txt  全量 smoke 差分 + weapp 产物锚点 / wxml 原生标签 / 禁区类 / eslint
#
# 约定（Accepted Plan Rev 3）：
#   * 每个产物首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=<true|false>`，
#     末行 `# RESULT=PASS|FAIL`，中间只输出 `NAME=VALUE` token（tmp/ 不作证据，
#     原始 vitest/build 日志留在 TMPDIR 由退出清理）。
#   * 证据必须在 fix commit **之后**生成：dirty=true 时判定 FAIL。
#   * 重命令（npm run smoke / npm run build:weapp）经 heavy-run.sh 取锁；锁只覆盖单条命令。
#   * node 22 为硬要求（Taro v4 在 node 24 报 module is not defined in ES module scope）。
#   * vitest 子集按 `it` 标题前缀 `R1-`/`R2-` 过滤；子集为空不算通过——
#     每个 mode 断言 token 行数下限（min_tokens）。
#   * R4 全量 smoke 口径（§0.1 / D9）：失败文件集 ⊆ {cart-item-nav-2963.test.jsx}，
#     该既存红与本单无关（#2964 接管）；出现其它失败文件即本单引入回归。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="5b812c0df178c3b7e2041fa7f3d655a4f0ce8a8d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="5b812c0df178c3b7e2041fa7f3d655a4f0ce8a8d"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "Usage: bash scripts/verify-2967.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

OUT_DIR="$ROOT/docs/evidence/2967"
mkdir -p "$OUT_DIR"

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
TEST_FILE="scripts/page-smoke/detail-sn-fulltext-2967.test.jsx"
H5_SRC="$ROOT/frontend-mobile/src/pages/Detail.jsx"
WEAPP_SRC="$ROOT/frontend-mobile/src/pages-weapp/Detail.jsx"
UI_DOC="$ROOT/docs/spec/ui/ui.md"
CASES_DOC="$ROOT/docs/cases/cart.md"
KNOWN_RED="cart-item-nav-2963.test.jsx"

FIX_SHA="$(git rev-parse HEAD)"
FIX_SHORT="$(git rev-parse --short=10 HEAD)"
BUILD_TAG="1.0.${FIX_SHORT}"
DIRTY="false"
if [ -n "$(git status --porcelain --untracked-files=no -- frontend-mobile docs scripts ':(exclude)docs/evidence' 2>/dev/null)" ]; then
  DIRTY="true"
fi

# ---- node 22（Taro v4 / vitest 构建链） -------------------------------------
NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.23.5/bin" "$HOME/.nvm/versions/node/v22.22.3/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done
if [ -z "$NODE_BIN" ]; then
  echo "RISK:no-node-v22" >&2
  exit 3
fi
export PATH="$NODE_BIN:$PATH"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-2967-XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# ---------------------------------------------------------------- helpers
FAILS=0
TOKEN_COUNT=0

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

# vitest_run <title-pattern> <log> — 定向 vitest 亦经 heavy-run（host 锁，#2651）
vitest_run() {
  local pattern="$1" log="$2"
  ( cd "$ROOT/frontend-mobile" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t "$pattern" ) >"$log" 2>&1
}

# vitest_run_file <log> — whole #2967 test file (R1 + R2)
vitest_run_file() {
  local log="$1"
  ( cd "$ROOT/frontend-mobile" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" ) >"$log" 2>&1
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

# ---------------------------------------------------------------- r1: H5
r1() {
  local log="$WORK/r1-vitest.log"
  vitest_run 'R1-' "$log"
  local rc=$?
  token_want VITEST_EXIT "$rc" 0
  token_from H5_SN_FULL_TEXT 1 "$log"
  token_from H5_SN_NO_TRUNCATE 1 "$log"
  token_from H5_SN_WORD_BREAK 'break-all' "$log"
  token_from H5_TITLE_SINGLE_LINE 1 "$log"
  token_from H5_DEPOSIT_PRESENT 1 "$log"
  token_from NAIVE_TRUNCATE_RED 1 "$log"
  return 0
}

# ---------------------------------------------------------------- r2: weapp
r2() {
  local log="$WORK/r2-vitest.log"
  vitest_run 'R2-' "$log"
  local rc=$?
  token_want VITEST_EXIT "$rc" 0
  token_from WEAPP_SN_FULL_TEXT 1 "$log"
  token_from WEAPP_SN_WORD_BREAK 'break-all' "$log"
  token_from WEAPP_TITLE_ELLIPSIS_KEPT 1 "$log"
  token_from WEAPP_DEPOSIT_PRESENT 1 "$log"
  return 0
}

# ---------------------------------------------------------------- r3: docs
r3() {
  local ui_dsn=0 ui_breakall=0 cases_seq4=0 cases_sn=0
  local seq4_line
  # ui.md：§2.8 必须有「信息卡展示（#2967）」小节 + 识别码只读行 + break-all 口径。
  grep -q '信息卡展示（#2967）' "$UI_DOC" && grep -q '识别码' "$UI_DOC" && ui_dsn=1
  grep -q "wordBreak: 'break-all'" "$UI_DOC" && ui_breakall=1
  # cart.md：C-01 的 seq: 4 displays 必须写「识别码」+「全文」，不得再写「识别码全文」这种超前口径。
  seq4_line="$(grep -n -A12 '^  - seq: 4$' "$CASES_DOC" | grep 'displays:' | head -1)"
  if [ -n "$seq4_line" ] && printf '%s' "$seq4_line" | grep -q '识别码' && printf '%s' "$seq4_line" | grep -q '全文'; then
    cases_seq4=1
  fi
  # cart.md：#2967 小节（详情页落点）与 break-all 口径同源可见。
  grep -q '### 详情页识别码全文（#2967）' "$CASES_DOC" && grep -q "wordBreak: 'break-all'" "$CASES_DOC" && cases_sn=1
  token_want DOC_UI_DETAIL_SN "$ui_dsn" 1
  token_want DOC_UI_BREAK_ALL "$ui_breakall" 1
  token_want DOC_CASES_SEQ4 "$cases_seq4" 1
  token_want DOC_CASES_SN "$cases_sn" 1
  token_want DOCS_EXIT 0 0
  return 0
}

# ---------------------------------------------------------------- r4: smoke + artifact
# 从 `npm run smoke` 输出解析失败文件集（vitest 的 `FAIL  <file> > ...` 行）。
smoke_failed_files() {
  local log="$1"
  grep -E '^[[:space:]]*FAIL[[:space:]]' "$log" 2>/dev/null \
    | grep -oE 'scripts/page-smoke/[^ >]+\.test\.jsx' | sort -u
}

r4() {
  local dist="$ROOT/frontend-mobile/dist-weapp"
  local page="$dist/pages-weapp/detail/index.js"

  # ① 本单用例文件单独全绿（硬判据）
  local detail_log="$WORK/r4-detail-vitest.log"
  vitest_run_file "$detail_log"
  local detail_rc=$?
  token_want DETAIL_TEST_EXIT "$detail_rc" 0

  # ② 全量 smoke 差分（既存红登记：cart-item-nav-2963.test.jsx，与本单无关）
  local smoke_log="$WORK/r4-smoke.log"
  ( cd "$ROOT/frontend-mobile" && heavy npm run smoke ) >"$smoke_log" 2>&1
  local smoke_rc=$?
  local failed_file_list unexpected=0
  failed_file_list="$(smoke_failed_files "$smoke_log")"
  # 失败集差分按基名比较：smoke 输出的是 `scripts/page-smoke/<file>`，登记值是基名。
  if [ -n "$failed_file_list" ]; then
    unexpected="$(printf '%s\n' "$failed_file_list" | sed '/^$/d' | awk -F/ -v k="$KNOWN_RED" '$NF != k' | wc -l | tr -d ' ')"
  fi
  # 诊断：失败文件集落 tmp/（非证据），便于人工复核差分口径。
  cp "$smoke_log" "$ROOT/tmp/smoke-2967-r4.log" 2>/dev/null || true
  # 已登记既存红（§0.1 / D9）：值与计划逐字一致；本行是登记，判据在下一行。
  token SMOKE_KNOWN_RED_FILES "$KNOWN_RED"
  token_want SMOKE_UNEXPECTED_RED_FILES "$unexpected" 0
  # 实测记录（不作判据；#2964 落地后应为 0）。
  token RECORDED_SMOKE_EXIT "$smoke_rc"

  # ③ 不复用旧产物：先删干净再构建（脏产物会让 ARTIFACT_* 恒真）。
  rm -rf "$dist"
  ( cd "$ROOT/frontend-mobile" && heavy npm run build:weapp ) >"$WORK/r4-build.log" 2>&1
  local build_rc=$?
  token_want WEAPP_BUILD_EXIT "$build_rc" 0

  local detail_sn=0 break_all=0
  if [ -f "$page" ]; then
    grep -q 'detail-sn' "$page" && detail_sn=1
    grep -q 'break-all' "$page" && break_all=1
  fi
  token_want ARTIFACT_DETAIL_SN "$detail_sn" 1
  token_want ARTIFACT_BREAK_ALL "$break_all" 1

  # ④ weapp 可达路径不得出现原生 HTML 交互/媒体标签（base.wxml 为运行时基座，排除）。
  local native_tag=0
  if [ -d "$dist" ]; then
    native_tag="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$dist" --include='*.wxml' 2>/dev/null \
      | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  fi
  token_want WXML_NATIVE_TAG "$native_tag" 0

  # ⑤ 本单新增行不得引入 weapp 禁区类（space-x/y、分数类、变体类、透明度类、任意值 [...]）。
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
      frontend-mobile/src/pages/Detail.jsx "$TEST_FILE" 2>/dev/null \
      | grep '^+' | grep -v '^+++' \
      | grep -oE "className=[\"'][^\"']*[\"']|className: *'[^']*'" \
      | sed -E "s/^className[:=][[:space:]]*[\"']//; s/[\"']$//" | tr ' ' '\n' | sed '/^$/d'
  } >"$added" 2>/dev/null || true
  if [ -s "$added" ]; then
    forbidden="$(grep -cE '^(space-[xy]-.*|(hover|focus|active|first|last|sm|md|lg|xl|2xl):.*|[^ ]*[0-9]/[0-9][^ ]*|[^ ]*\[[^ ]*)$' "$added" 2>/dev/null || true)"
    [ -n "$forbidden" ] || forbidden=0
  fi
  token_want FORBIDDEN_CLASS_ADDED "$forbidden" 0

  # ⑥ 定向 eslint（error 数必须为 0；warning 不阻塞）。
  local esl_json="$WORK/r4-eslint.json" esl_errors=0
  ( cd "$ROOT/frontend-mobile" && npx eslint --format json src/pages/Detail.jsx src/pages-weapp/Detail.jsx "$TEST_FILE" ) >"$esl_json" 2>"$WORK/r4-eslint.err"
  esl_errors="$(node -e 'const fs=require("fs");let n=0;try{const a=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));for(const f of a)n+=f.errorCount||0}catch(e){n=-1}console.log(n)' "$esl_json" 2>/dev/null || echo -1)"
  token_want ESLINT_ERRORS "$esl_errors" 0
  return 0
}

case "$MODE" in
  r1) run_mode r1 "$OUT_DIR/R1-h5-sn-fulltext.txt" r1 7 ;;
  r2) run_mode r2 "$OUT_DIR/R2-weapp-sn-fulltext.txt" r2 5 ;;
  r3) run_mode r3 "$OUT_DIR/R3-docs.txt" r3 5 ;;
  r4) run_mode r4 "$OUT_DIR/R4-smoke-artifact.txt" r4 10 ;;
esac
