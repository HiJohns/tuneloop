#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2732.sh — 证据生成器（#2732 PC 登录失败页全中文 + 文案单一出口）
#
# 行定义（Accepted Plan #2732 / Decision Lock D1–D11）：
#   r1  文案 owner 纯函数单测 + 修前片段红绿        → docs/evidence/2732/R1-copy-unit.txt
#   r2  失败视图接线静态断言 + 修前片段注入负例     → docs/evidence/2732/R2-wiring-static.txt
#   r3  ESLint + PC 构建 + #2708 回调单测回归       → docs/evidence/2732/R3-build-lint.txt
#   r4  api.md 失败页文案口径断言                   → docs/evidence/2732/R4-docs.txt
#
# 用法：bash scripts/verify-2732.sh <r1|r2|r3|r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="b42254238e36c7a5a36e0a70618785e956211408"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2732
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22（Taro/vite 工具链与 node --test 的约定版本）：显式探测，缺失即非 0 退出并记 RISK。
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

APP_JSX="frontend-pc/src/App.jsx"
COPY_OWNER="frontend-pc/src/services/authCallbackFailure.js"
COPY_TEST="frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs"
EXISTING_CALLBACK_TEST="frontend-pc/tests/authCallbackFailure.test.mjs"
API_DOC="docs/spec/api/api.md"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

# 干净 worktree 没有 node_modules（被 gitignore）：优先复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -d "$REPO/frontend-pc/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-pc/node_modules" ]; then
    ln -s "$main/frontend-pc/node_modules" "$REPO/frontend-pc/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-pc" && heavy npm ci --prefer-offline --no-audit --no-fund )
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

case "$MODE" in
r1)
  node --test "$COPY_TEST" > "$LOG" 2>&1
  rc=$?
  RC=$rc
  echo "COPY_TEST_EXIT=$rc" >> "$LOG"
  require_tokens "$LOG" \
    "TITLE_CHINESE=1" "RETRY_CHINESE=1" "GUIDANCE_CHINESE=1" "NO_ENGLISH_CHROME=1" \
    "CASE_ORG_CONTEXT_MISSING=1" "CASE_TOKEN_EXCHANGE=1" "CASE_NETWORK_FALLBACK=1" \
    "CASE_QUERY_ERROR_MAPPED=1" "CASE_MISSING_CODE=1" "PRE_FIX_RED=1"
  finish "R1-copy-unit.txt"
  ;;
r2)
  INJECT_DIR="$REPO/tmp/verify-2732-inject"
  mkdir -p "$INJECT_DIR"
  APP_JSX="$APP_JSX" node --input-type=module > "$LOG" 2>&1 <<'NODE'
import { readFileSync, writeFileSync } from 'node:fs'
const APP = process.env.APP_JSX
const source = readFileSync(APP, 'utf8')
const start = source.indexOf('if (errorMsg) {')
const end = start === -1 ? -1 : source.indexOf('if (loading) {', start)
if (start === -1 || end === -1) { console.error('FATAL: failure-view fragment not found'); process.exit(2) }
const fragment = source.slice(start, end)

// JSX 可见文本节点 = `>` 与 `<` 之间、不含 `{`/`}` 的连续文本（属性/表达式绑定不算文案）。
const textNodes = (src) => {
  const out = []
  const re = />([^<>{}]+)</g
  let m = re.exec(src)
  while (m) {
    const t = m[1].trim()
    if (t) out.push(t)
    m = re.exec(src)
  }
  return out
}
const englishWords = (s) => String(s).match(/[A-Za-z]{4,}/g) || []

let fail = 0
const token = (name, ok, detail) => {
  console.log(`${name}=${ok ? 1 : 0}`)
  if (!ok) { fail = 1; if (detail) console.error(`ASSERT_FAIL: ${name}: ${detail}`) }
}

token('APP_TITLE_FROM_COPY', fragment.includes('{CALLBACK_FAILURE_COPY.title}'))
token('APP_RETRY_FROM_COPY', fragment.includes('{CALLBACK_FAILURE_COPY.retryLabel}'))
token('APP_GUIDANCE_FROM_COPY', fragment.includes('{CALLBACK_FAILURE_COPY.guidance}'))

const nodes = textNodes(fragment)
const hits = nodes.flatMap(englishWords)
token('APP_BLOCK_NO_ENGLISH', nodes.length === 0 && hits.length === 0, `inline=${JSON.stringify(nodes)} english=${hits.join(',')}`)
token('APP_NO_CONSOLE_HINT', !fragment.includes('Check browser console') && !fragment.includes('F12'))
token('APP_KEEPS_CONSOLE_DIAG',
  /console\.error\([^)]*\[CALLBACK DEBUG\] exchange rejected/.test(source) &&
  /console\.error\([^)]*\[CALLBACK DEBUG\] exchange FAILED/.test(source) &&
  source.includes('describeOAuthErrorParam(error)'))

// 负例：修前片段注入必须被同一检测识别为英文（守卫非恒真）。
const PRE_FIX = `
  if (errorMsg) {
    return (
      <div>
        <h2 style={{ color: 'red' }}>Authentication Error</h2>
        <p>{errorMsg}</p>
        <p style={{ color: '#666' }}>Check browser console (F12) for debug details</p>
        <button onClick={() => window.location.href = getOAuthUrl()}>
          Retry Login
        </button>
      </div>
    )
  }
`
writeFileSync('tmp/verify-2732-inject/app-raw.jsx', PRE_FIX)
const injected = readFileSync('tmp/verify-2732-inject/app-raw.jsx', 'utf8')
const injectedHits = textNodes(injected).flatMap(englishWords)
token('INJECT_RAW_DETECTED', injectedHits.length >= 3, `hits=${injectedHits.join(',')}`)
// 「同一守卫作用在注入片段上必须判红」：修前片段存在内联文本 → APP_BLOCK_NO_ENGLISH 会为 0。
const injectedWouldPass = textNodes(injected).length === 0 && injectedHits.length === 0
token('STATIC_INJECT_RED', injectedWouldPass === false)
console.log(`WIRING_EXIT=${fail === 0 ? 0 : 1}`)
process.exit(fail === 0 ? 0 : 1)
NODE
  rc=$?
  RC=$rc
  finish "R2-wiring-static.txt"
  ;;
r3)
  ensure_frontend_deps || { echo "PC_BUILD=1" >> "$LOG"; RC=1; finish "R3-build-lint.txt"; }
  ( cd frontend-pc && npx eslint src/App.jsx src/services/authCallbackFailure.js tests/authCallbackFailureCopy-2732.test.mjs ) >> "$LOG" 2>&1
  lint_rc=$?
  echo "LINT_EXIT=$lint_rc" >> "$LOG"

  ( cd frontend-pc && heavy npm run build ) >> "$LOG" 2>&1
  build_rc=$?
  echo "PC_BUILD=$build_rc" >> "$LOG"

  node --test "$COPY_TEST" >> "$LOG" 2>&1
  copy_test_rc=$?
  echo "COPY_TEST_EXIT=$copy_test_rc" >> "$LOG"

  node --test "$EXISTING_CALLBACK_TEST" >> "$LOG" 2>&1
  existing_rc=$?
  echo "EXISTING_CALLBACK_TEST_EXIT=$existing_rc" >> "$LOG"

  RC=0
  [ "$lint_rc" = "0" ] || RC=1
  [ "$build_rc" = "0" ] || RC=1
  [ "$copy_test_rc" = "0" ] || RC=1
  [ "$existing_rc" = "0" ] || RC=1
  require_tokens "$LOG" "LINT_EXIT=0" "PC_BUILD=0" "COPY_TEST_EXIT=0" "EXISTING_CALLBACK_TEST_EXIT=0"
  finish "R3-build-lint.txt"
  ;;
r4)
  # 只截取 50202 PC 处置段落（含本单追加的失败页文案口径），避免把整份 api.md 当证据。
  awk '/50202 的 PC 处置/{on=1} on{print} on && /^---$/{exit}' "$API_DOC" > "$LOG"
  RC=0
  # R4 正向 token：文案单一 owner / 中文 chrome / ?error 映射。
  require_tokens "$LOG" "CALLBACK_FAILURE_COPY" "登录失败" "重新登录"
  if grep -Fq -- "CALLBACK_FAILURE_COPY" "$LOG" && grep -Fq -- "单一提供" "$LOG"; then
    echo "API_COPY_OWNER_DOC=1" >> "$LOG"
  else
    echo "API_COPY_OWNER_DOC=0" >> "$LOG"; RC=1
  fi
  # 英文 chrome / 开发者提示必须被明令禁止，且不得出现「允许英文」式反向表述。
  if grep -Fq -- "禁止" "$LOG" && grep -Fq -- "英文 chrome" "$LOG" && grep -Fq -- "开发者提示" "$LOG" \
     && ! grep -Fq -- "允许英文" "$LOG"; then
    echo "API_NO_ENGLISH_CHROME=1" >> "$LOG"
  else
    echo "API_NO_ENGLISH_CHROME=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- "?error" "$LOG" && grep -Fq -- "describeOAuthErrorParam" "$LOG" && grep -Fq -- "ASCII" "$LOG"; then
    echo "API_QUERY_ERROR_DOC=1" >> "$LOG"
  else
    echo "API_QUERY_ERROR_DOC=0" >> "$LOG"; RC=1
  fi
  # 负例：反向表述必须判红（缺失任一 token 即非 0）。
  echo "DOCS_EXIT=$RC" >> "$LOG"
  require_tokens "$LOG" "DOCS_EXIT=0" "API_COPY_OWNER_DOC=1" "API_NO_ENGLISH_CHROME=1" "API_QUERY_ERROR_DOC=1"
  finish "R4-docs.txt"
  ;;
esac
