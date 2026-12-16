#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3081.sh — evidence runner for #3081
#   下单页协议提示 / 物流费提示统一为 13px 品牌红（#C21838）
#
# 用法：bash scripts/verify-3081.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3081/R1-render-notice.txt
#       jsdom 真实 `render(`：6 个渲染站点（H5/weapp × 单件押金 / 单件零押金 / 批量）
#       逐站点读渲染后的内联 style；协议提示 4 个源码站点、物流费 6 个渲染站点；
#       共享 base（13px / 500 / `20px` / `#C21838`）+ 语义差异 + 旧形态 0 + 修前形态自证伪
#       → LEGAL_SITES / WARN_SITES / LEGAL_* / WARN_* / BASE_WEIGHT_500 / SHARED_BASE_SAME
#         / LEGAL_GAP_ONCE / OLD_GRAY_SITES / OLD_RED_SITES / NAIVE_SELFTEST_RED / VITEST_EXIT
#   r2  docs/evidence/3081/R2-weapp-artifact.txt
#       `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`，对编译产物 JS 做共享常量
#       签名窗口探针（#C21838 + fontSize:13 + lineHeight:"20px" + fontWeight:500 共现），
#       含探针自证伪、原生标签 0、新增禁区类 0
#       → WEAPP_BUILD_EXIT / PRODUCT_NOTICE_BASE / PROBE_SELFTEST / NATIVE_HTML_TAGS
#         / FORBIDDEN_CLASS_ADDED
#   r3  docs/evidence/3081/R3-docs.txt
#       `docs/spec/ui/ui.md` 下单页协议提示与物流费样式两处口径（内容锚定）
#       → DOCS_EXIT / UI_NOTICE_SPEC / UI_NOTICE_SHARED / UI_NOTICE_OLD_SPLIT_REMOVED
#       → UI_NOTICE_RETURN_SEPARATED（负例：§2.22 提到「归还页」的句子不得写成
#         品牌红 #C21838 —— 归还页 ReturnConfirm.jsx 仍是 text-red-500/#ef4444，
#         本单明确不动它；把未收敛位点写成品牌红 = 文档 ↔ 实现新冲突）
#   r4  docs/evidence/3081/R4-checkout-regression.txt
#       既有 5 个 checkout 冒烟用例回归，且这 5 个文件未被本单改动
#       → CHECKOUT_REGRESSION_FILES / CHECKOUT_REGRESSION_EXIT / CHECKOUT_REGRESSION_UNCHANGED
#   r5  docs/evidence/3081/R5-eslint.txt
#       4 个变更源文件的 ESLint（no-undef 必须为 0）
#       → ESLINT_EXIT / LINT_NO_UNDEF
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint / npm run build:weapp）经 scripts/heavy-run.sh
#     （host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担；
#     `npm run build:weapp` 是 r2 的必要证据命令，在本单执行。
#
# 产物生成顺序（重要）：`verify_lib_finish` 会对账**全部**合同行，因此在其余四份产物
# 落盘之前先跑 r2 会得 RESULT: FAIL。推荐顺序：
#   r1 → r3 → r4 → r5 → r2（此时五份产物齐备，r2 判绿）→ 再跑其余（幂等重写为 PASS）。
# 五份产物齐备后任意模式重跑均判绿，且每个模式只做一次重命令。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="a23c3f954967640b5592c062a6dc5a733a4efdaa"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3081
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# log_token NAME LOG [DEFAULT] — 采集 `NAME=<int>`（vitest reporter 可能给行加前缀/缩进）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# node22_env — Taro v4 在 Node 24 下报 `module is not defined`；本仓约定 v22。
node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; break; fi
  done
  node -v 2>/dev/null || echo unknown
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
  return 1
}

# run_vitest <args...> — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local log="$1"
  shift
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found" > "$log"
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1
}

# ---------------------------------------------------------------------------
# r2 探针：签名窗口（禁止整文件单关键字 grep —— #2735 教训：同文件恒真）。
# ---------------------------------------------------------------------------
PROBE_PY="$WORK/probe.py"
cat > "$PROBE_PY" <<'PROBE_PY_EOF'
import os
import re
import sys

TOKENS = [
    r'#C21838',
    r'fontSize\s*:\s*13\b',
    r'lineHeight\s*:\s*"20px"',
    r'fontWeight\s*:\s*500\b',
]
WINDOW = 240


def signature_window(src):
    """共享 base 四项是否在同一个 <=240 字符窗口内共现（锚点 = 品牌色）。"""
    for m in re.finditer(re.escape('#C21838'), src):
        start = max(0, m.start() - WINDOW)
        end = min(len(src), m.start() + WINDOW)
        frag = src[start:end]
        if all(re.search(tok, frag) for tok in TOKENS):
            return True
    return False


dist = os.environ['DIST']
hits = []
scanned = 0
for root, _dirs, files in os.walk(dist):
    for name in files:
        if not name.endswith('.js'):
            continue
        path = os.path.join(root, name)
        scanned += 1
        try:
            src = open(path, encoding='utf-8', errors='replace').read()
        except OSError:
            continue
        if '#C21838' not in src:
            continue
        if signature_window(src):
            hits.append(os.path.relpath(path, dist))

print(f"# scanned js files: {scanned}")
for h in hits[:10]:
    print(f"PRODUCT_NOTICE_FILE={h}")
print(f"PRODUCT_NOTICE_BASE={1 if hits else 0}")

# 探针自证伪：同一窗口内缺任意一项都必须不命中（窗口不能退化成单关键字）。
seed = 'color:"#C21838",fontSize:13,lineHeight:"20px",fontWeight:500'
dropped = [
    'color:"#9CA3AF",fontSize:13,lineHeight:"20px",fontWeight:500',
    'color:"#C21838",fontSize:12,lineHeight:"20px",fontWeight:500',
    'color:"#C21838",fontSize:13,lineHeight:"18px",fontWeight:500',
    'color:"#C21838",fontSize:13,lineHeight:"20px",fontWeight:400',
]
selftest = signature_window(seed) and not any(signature_window(d) for d in dropped)
print(f"PROBE_SELFTEST={1 if selftest else 0}")
if not hits:
    sys.exit(1)
PROBE_PY_EOF

case "$MODE" in
  r1)
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      for t in LEGAL_SITES WARN_SITES LEGAL_FONT_13 LEGAL_LINE_20 LEGAL_COLOR_BRAND \
               LEGAL_ALIGN_CENTER WARN_FONT_13 WARN_LINE_20 WARN_COLOR_BRAND WARN_ALIGN_LEFT \
               BASE_WEIGHT_500 SHARED_BASE_SAME LEGAL_GAP_ONCE OLD_GRAY_SITES OLD_RED_SITES \
               NAIVE_SELFTEST_RED; do
        emit "$t" 0
      done
      emit VITEST_EXIT 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" scripts/page-smoke/checkout-notice-styles-3081.test.jsx
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(LEGAL_|WARN_|BASE_|SHARED_|OLD_|NAIVE_|Tests |Test Files|not ok|FAIL)" \
      "$WORK/vitest.clean.log" | tail -25

    emit LEGAL_SITES "$(log_token LEGAL_SITES "$WORK/vitest.clean.log" 0)"
    emit WARN_SITES "$(log_token WARN_SITES "$WORK/vitest.clean.log" 0)"
    emit LEGAL_FONT_13 "$(log_token LEGAL_FONT_13 "$WORK/vitest.clean.log" 0)"
    emit LEGAL_LINE_20 "$(log_token LEGAL_LINE_20 "$WORK/vitest.clean.log" 0)"
    emit LEGAL_COLOR_BRAND "$(log_token LEGAL_COLOR_BRAND "$WORK/vitest.clean.log" 0)"
    emit LEGAL_ALIGN_CENTER "$(log_token LEGAL_ALIGN_CENTER "$WORK/vitest.clean.log" 0)"
    emit WARN_FONT_13 "$(log_token WARN_FONT_13 "$WORK/vitest.clean.log" 0)"
    emit WARN_LINE_20 "$(log_token WARN_LINE_20 "$WORK/vitest.clean.log" 0)"
    emit WARN_COLOR_BRAND "$(log_token WARN_COLOR_BRAND "$WORK/vitest.clean.log" 0)"
    emit WARN_ALIGN_LEFT "$(log_token WARN_ALIGN_LEFT "$WORK/vitest.clean.log" 0)"
    emit BASE_WEIGHT_500 "$(log_token BASE_WEIGHT_500 "$WORK/vitest.clean.log" 0)"
    emit SHARED_BASE_SAME "$(log_token SHARED_BASE_SAME "$WORK/vitest.clean.log" 0)"
    emit LEGAL_GAP_ONCE "$(log_token LEGAL_GAP_ONCE "$WORK/vitest.clean.log" 0)"
    emit OLD_GRAY_SITES "$(log_token OLD_GRAY_SITES "$WORK/vitest.clean.log" 0)"
    emit OLD_RED_SITES "$(log_token OLD_RED_SITES "$WORK/vitest.clean.log" 0)"
    emit NAIVE_SELFTEST_RED "$(log_token NAIVE_SELFTEST_RED "$WORK/vitest.clean.log" 0)"
    emit VITEST_EXIT "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi
    ;;

  r2)
    DIST="frontend-mobile/dist-weapp"
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit WEAPP_BUILD_EXIT 2
    else
      # 不复用旧产物：先删干净再构建（脏产物会让 PRODUCT_* 恒真）。
      rm -rf "$DIST"
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env
        heavy npm run build:weapp
      ) > "$WORK/build.log" 2>&1
      BUILD_EXIT=$?
      strip_ansi "$WORK/build.log" > "$WORK/build.clean.log"
      tail -5 "$WORK/build.clean.log"
      emit WEAPP_BUILD_EXIT "$BUILD_EXIT"
      if [ "$BUILD_EXIT" -ne 0 ]; then
        echo "--- build output (tail) ---" >&2
        tail -30 "$WORK/build.clean.log" >&2
      fi
    fi

    if [ ! -d "$DIST" ]; then
      echo "MISSING_ARTIFACT: $DIST" >&2
      emit PRODUCT_NOTICE_BASE 0
      emit PROBE_SELFTEST 0
    else
      DIST="$(cd "$DIST" && pwd)" python3 "$PROBE_PY" > "$WORK/probe.log" 2>&1
      PROBE_EXIT=$?
      cat "$WORK/probe.log"
      emit PRODUCT_NOTICE_BASE "$(log_token PRODUCT_NOTICE_BASE "$WORK/probe.log" 0)"
      emit PROBE_SELFTEST "$(log_token PROBE_SELFTEST "$WORK/probe.log" 0)"
      if [ "$PROBE_EXIT" -ne 0 ]; then
        echo "PROBE: shared notice base not found in weapp artifact (exit=$PROBE_EXIT)" >&2
      fi
    fi

    # weapp 可达路径不得出现原生 HTML 交互/媒体标签（base.wxml 是运行时基座，排除）。
    NATIVE_HITS=""
    if [ -d "$DIST" ]; then
      NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST" \
        --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
    fi
    if [ -z "$NATIVE_HITS" ]; then
      emit NATIVE_HTML_TAGS 0
    else
      printf '%s\n' "$NATIVE_HITS"
      emit NATIVE_HTML_TAGS "$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')"
    fi

    # fix commit 新增行不得引入 weapp 禁区类（D4：只允许内联 style）。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    ADDED="$(git diff "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" -- \
      frontend-mobile/src/pages/Checkout.jsx \
      frontend-mobile/src/pages-weapp/Checkout.jsx \
      frontend-mobile/src/utils/noticeStyles.mjs 2>/dev/null \
      | grep -E '^\+' | grep -v '^+++' || true)"
    FORBIDDEN="$(printf '%s\n' "$ADDED" \
      | grep -E 'text-\[|space-y|space-x|active:|hover:|focus:|first:|last:|sm:|md:|lg:|bg-[a-z]+-[0-9]+/[0-9]|w-[0-9]+/[0-9]|top-[0-9]+/[0-9]' || true)"
    if [ -z "$FORBIDDEN" ]; then
      emit FORBIDDEN_CLASS_ADDED 0
    else
      printf '%s\n' "$FORBIDDEN"
      emit FORBIDDEN_CLASS_ADDED "$(printf '%s\n' "$FORBIDDEN" | wc -l | tr -d ' ')"
    fi
    ;;

  r3)
    UI_DOC="docs/spec/ui/ui.md"
    # 内容锚定：协议提示段 + 紧随其后的「**样式**」段（不引用行号，行号会漂移）。
    python3 - "$UI_DOC" > "$WORK/sections.txt" <<'PY'
import sys

text = open(sys.argv[1], encoding='utf-8').read()
marker = '**下单页协议提示（#2273）**'
start = text.find(marker)
if start == -1:
    print('MISSING_SECTION')
    sys.exit(0)
style = text.find('**样式**', start + len(marker))
end = -1
if style != -1:
    end = text.find('\n\n', style)
    if end == -1:
        end = min(len(text), style + 4000)
if end == -1:
    end = text.find('\n\n', start + len(marker))
    if end == -1:
        end = min(len(text), start + 4000)
print(text[start:end])
PY
    SECTION="$(cat "$WORK/sections.txt")"
    printf '%s\n' "$SECTION"

    UI_NOTICE_SPEC=0
    spec_hits=0
    for needle in '13px' '字重 500' '行高 20px' '#C21838' '下外边距 8px'; do
      if printf '%s' "$SECTION" | grep -Fq -- "$needle"; then spec_hits=$((spec_hits + 1)); fi
    done
    if [ "$spec_hits" -eq 5 ] && printf '%s' "$SECTION" | grep -Fq -- 'noticeStyles.mjs'; then
      UI_NOTICE_SPEC=1
    fi
    echo "# $UI_DOC protocol-notice markers: $spec_hits/5 (+noticeStyles.mjs)"

    UI_NOTICE_SHARED=0
    shared_hits=0
    for needle in 'noticeStyles.mjs' '共用' '仅对齐' '13px / 500 / `20px` / `#C21838`'; do
      if printf '%s' "$SECTION" | grep -Fq -- "$needle"; then shared_hits=$((shared_hits + 1)); fi
    done
    if [ "$shared_hits" -eq 4 ]; then UI_NOTICE_SHARED=1; fi
    echo "# $UI_DOC shared-base markers: $shared_hits/4"

    UI_NOTICE_OLD_SPLIT_REMOVED=1
    if grep -Fq -- '12px 常规字重，与物流费提醒的 13px 中等字重区分' "$UI_DOC"; then
      UI_NOTICE_OLD_SPLIT_REMOVED=0
    fi
    if grep -Fq -- '居中灰色纯文本' "$UI_DOC"; then
      UI_NOTICE_OLD_SPLIT_REMOVED=0
    fi

    # 归还页口径负例（Round 1 Bug 1）：§2.22 里凡提到「归还页」的句子都不得声称品牌红
    # #C21838，且至少要有一句点明它仍是 text-red-500/#ef4444（未纳入本单，跟进 #3084）。
    # 按句子判定，避免「同段里下单页=品牌红」被误伤。
    python3 - "$UI_DOC" > "$WORK/return-page.txt" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'^### 2\.22[ \t].*$', text, re.M)
if not m:
    print('MISSING_SECTION_2_22')
    print('RETURN_PAGE_RED=0')
    print('RETURN_PAGE_BRAND=0')
    sys.exit(0)
rest = text[m.end():]
nxt = re.search(r'^### ', rest, re.M)
section = rest[:nxt.start()] if nxt else rest
red = brand = 0
for sent in re.split(r'[。\n]', section):
    if '归还页' not in sent:
        continue
    hit_red = bool(re.search(r'#ef4444|text-red-500', sent, re.I))
    hit_brand = bool(re.search(r'#C21838', sent, re.I))
    if hit_red:
        red += 1
    if hit_brand:
        brand += 1
    print('RETURN_PAGE_SENTENCE=%s' % ' '.join(sent.split())[:160])
print('RETURN_PAGE_RED=%d' % (1 if red else 0))
print('RETURN_PAGE_BRAND=%d' % (1 if brand else 0))
PY
    cat "$WORK/return-page.txt"
    RETURN_PAGE_RED="$(log_token RETURN_PAGE_RED "$WORK/return-page.txt" 0)"
    RETURN_PAGE_BRAND="$(log_token RETURN_PAGE_BRAND "$WORK/return-page.txt" 0)"
    UI_NOTICE_RETURN_SEPARATED=0
    if [ "$RETURN_PAGE_RED" = "1" ] && [ "$RETURN_PAGE_BRAND" = "0" ]; then
      UI_NOTICE_RETURN_SEPARATED=1
    fi
    echo "# $UI_DOC return-page markers: RED=$RETURN_PAGE_RED BRAND=$RETURN_PAGE_BRAND (want RED=1 BRAND=0)"

    emit UI_NOTICE_SPEC "$UI_NOTICE_SPEC"
    emit UI_NOTICE_SHARED "$UI_NOTICE_SHARED"
    emit UI_NOTICE_OLD_SPLIT_REMOVED "$UI_NOTICE_OLD_SPLIT_REMOVED"
    emit UI_NOTICE_RETURN_SEPARATED "$UI_NOTICE_RETURN_SEPARATED"

    DOCS_EXIT=1
    if [ "$UI_NOTICE_SPEC" = "1" ] && [ "$UI_NOTICE_SHARED" = "1" ] \
      && [ "$UI_NOTICE_OLD_SPLIT_REMOVED" = "1" ] && [ "$UI_NOTICE_RETURN_SEPARATED" = "1" ]; then
      DOCS_EXIT=0
    fi
    emit DOCS_EXIT "$DOCS_EXIT"
    ;;

  r4)
    CHECKOUT_TESTS=(
      scripts/page-smoke/checkout-batch-total-2436.test.jsx
      scripts/page-smoke/checkout-address-save-2774.test.jsx
      scripts/page-smoke/checkout-duplicate-address-2979.test.jsx
      scripts/page-smoke/staff-order-gate-2964.test.jsx
      scripts/page-smoke/rent-days-input.test.jsx
    )
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit CHECKOUT_REGRESSION_FILES 0
      emit CHECKOUT_REGRESSION_EXIT 2
      emit CHECKOUT_REGRESSION_UNCHANGED 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" "${CHECKOUT_TESTS[@]}"
    CHECKOUT_REGRESSION_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(Tests |Test Files |not ok|FAIL)" "$WORK/vitest.clean.log" | tail -10
    if [ "$CHECKOUT_REGRESSION_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi

    CHECKOUT_REGRESSION_FILES=0
    for t in "${CHECKOUT_TESTS[@]}"; do
      if [ -f "frontend-mobile/$t" ]; then CHECKOUT_REGRESSION_FILES=$((CHECKOUT_REGRESSION_FILES + 1)); fi
    done

    # 验收规则不得随实现一起改：这 5 个既有用例必须不在 fix commit 的改动集合里。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    CHANGED="$(git diff --name-only "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" 2>/dev/null || true)"
    CHECKOUT_REGRESSION_UNCHANGED=1
    for t in "${CHECKOUT_TESTS[@]}"; do
      if printf '%s\n' "$CHANGED" | grep -Fxq -- "frontend-mobile/$t"; then
        echo "REGRESSION_FILE_MODIFIED=$t"
        CHECKOUT_REGRESSION_UNCHANGED=0
      fi
    done

    emit CHECKOUT_REGRESSION_FILES "$CHECKOUT_REGRESSION_FILES"
    emit CHECKOUT_REGRESSION_EXIT "$CHECKOUT_REGRESSION_EXIT"
    emit CHECKOUT_REGRESSION_UNCHANGED "$CHECKOUT_REGRESSION_UNCHANGED"
    ;;

  r5)
    LINT_FILES=(
      src/utils/noticeStyles.mjs
      src/pages/Checkout.jsx
      src/pages-weapp/Checkout.jsx
      scripts/page-smoke/checkout-notice-styles-3081.test.jsx
    )
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit ESLINT_EXIT 2
      emit LINT_NO_UNDEF 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
      emit ESLINT_EXIT 2
      emit LINT_NO_UNDEF 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    (
      cd "$REPO/frontend-mobile" || exit 2
      heavy ./node_modules/.bin/eslint "${LINT_FILES[@]}"
    ) > "$WORK/eslint.log" 2>&1
    ESLINT_EXIT=$?
    # 页冒烟用例被项目 eslint 配置 `**/*.test.jsx` 全局忽略（既有约定），
    # 因此对新增用例再跑一次 `--no-ignore`，证明它自身也没有 no-undef。
    (
      cd "$REPO/frontend-mobile" || exit 2
      heavy ./node_modules/.bin/eslint --no-ignore \
        scripts/page-smoke/checkout-notice-styles-3081.test.jsx
    ) > "$WORK/eslint-test.log" 2>&1
    ESLINT_TEST_EXIT=$?
    strip_ansi "$WORK/eslint.log" > "$WORK/eslint.clean.log"
    strip_ansi "$WORK/eslint-test.log" >> "$WORK/eslint.clean.log"
    cat "$WORK/eslint.clean.log"
    if [ "$ESLINT_TEST_EXIT" -ne 0 ]; then
      ESLINT_EXIT="$ESLINT_TEST_EXIT"
    fi
    LINT_NO_UNDEF="$(grep -c "no-undef" "$WORK/eslint.clean.log" 2>/dev/null || true)"
    LINT_NO_UNDEF="${LINT_NO_UNDEF:-0}"
    for f in "${LINT_FILES[@]}"; do
      echo "LINT_FILE=frontend-mobile/$f"
    done
    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
