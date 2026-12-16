#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3084.sh — evidence runner for #3084
#   收敛同族下单辅助文案红字：支付页与归还页物流费提示 #ef4444 对比度不足
#
# 用法：bash scripts/verify-3084.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3084/R1-render-notice.txt
#       jsdom 真实 `render(`：weapp 支付页两个押金分支（押金扣除 / 快递到付）
#       + 归还页共享实现 1 个站点；逐站点读渲染后的内联 style，断言共享 base
#       （13px / 500 / `20px` / `#C21838`）、归还页 marginTop 0、旧形态 0、
#       修前形态自证伪；另计两个页面源文件内的 #C21838 字面量（NO_LOCAL_BASE）
#       → PAY_NOTICE_SITES / PAY_BRANCH_DISTINCT / PAY_FONT_13 / PAY_LINE_20
#         / PAY_COLOR_BRAND / PAY_WEIGHT_500 / PAY_ALIGN_LEFT / RETURN_NOTICE_SITES
#         / RETURN_FONT_13 / RETURN_LINE_20 / RETURN_COLOR_BRAND / RETURN_WEIGHT_500
#         / RETURN_GAP_ZERO / SHARED_BASE_SAME / NO_LOCAL_BASE / OLD_RED_SITES
#         / NAIVE_SELFTEST_RED / VITEST_EXIT
#   r2  docs/evidence/3084/R2-weapp-artifact.txt
#       `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`，对编译产物做共享常量
#       签名窗口探针（#C21838 + fontSize:13 + lineHeight:"20px" + fontWeight:500 共现），
#       含探针自证伪；归还页旧 Tailwind class 串 0；原生标签 0；新增禁区类 0
#       → WEAPP_BUILD_EXIT / PRODUCT_NOTICE_BASE / RETURN_OLD_CLASS_SIG
#         / PROBE_SELFTEST / NATIVE_HTML_TAGS / FORBIDDEN_CLASS_ADDED
#   r3  docs/evidence/3084/R3-docs.txt
#       `docs/spec/ui/ui.md` §2.22：三处共用同一 base（含支付页/归还页两个收敛面），
#       且 #3081 R3 的协议提示段与样式段子串不回归；§2.22 不得重新写入旧红口径
#       → DOCS_EXIT / UI_NOTICE_3081_SPEC / UI_NOTICE_3081_COMPAT
#         / UI_PAYMENT_SURFACE / UI_RETURN_SURFACE / UI_SECTION_NO_OLD_RED
#   r4  docs/evidence/3084/R4-regression.txt
#       既有 2 份冒烟用例（smoke.test.jsx / checkout-notice-styles-3081.test.jsx）
#       逐个回归，且这两份文件未被本单改动
#       → REGRESSION_FILES / REGRESSION_EXIT / REGRESSION_UNCHANGED
#   r5  docs/evidence/3084/R5-eslint.txt
#       3 个变更源文件的 ESLint（no-undef 必须为 0）
#       → ESLINT_EXIT / LINT_NO_UNDEF
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint / npm run build:weapp）经 scripts/heavy-run.sh
#     （host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担；
#     `npm run build:weapp` 是 r2 的必要证据命令，在本单执行一次。
#
# 产物生成顺序（重要）：`verify_lib_finish` 会对账**全部**合同行，因此在其余四份产物
# 落盘之前先跑 r2 会得 RESULT: FAIL。推荐顺序：
#   r3 → r5 → r4 → r1 → r2（此时五份产物齐备，r2 判绿）→ 再跑其余（幂等重写为 PASS）。
# 五份产物齐备后任意模式重跑均判绿，且每个模式只做一次重命令。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="70300e905820fcc563ac6e46f7bfc267eeb35936"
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

ISSUE=3084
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

# run_vitest <log> <test files...> — 缺基础设施时显式判红（不 skip 过绿）。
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

PAY_SRC="frontend-mobile/src/pages-weapp/payment/Payment.jsx"
RETURN_SRC="frontend-mobile/src/pages/ReturnConfirm.jsx"
TEST_SRC="frontend-mobile/scripts/page-smoke/payment-return-notice-3084.test.jsx"
UI_DOC="docs/spec/ui/ui.md"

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
      for t in PAY_NOTICE_SITES PAY_BRANCH_DISTINCT PAY_FONT_13 PAY_LINE_20 PAY_COLOR_BRAND \
               PAY_WEIGHT_500 PAY_ALIGN_LEFT RETURN_NOTICE_SITES RETURN_FONT_13 RETURN_LINE_20 \
               RETURN_COLOR_BRAND RETURN_WEIGHT_500 RETURN_GAP_ZERO SHARED_BASE_SAME \
               NO_LOCAL_BASE OLD_RED_SITES NAIVE_SELFTEST_RED; do
        emit "$t" 0
      done
      emit VITEST_EXIT 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" scripts/page-smoke/payment-return-notice-3084.test.jsx
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(PAY_|RETURN_|SHARED_|OLD_|NAIVE_|Tests |Test Files|not ok|FAIL)" \
      "$WORK/vitest.clean.log" | tail -25

    # D1 静态判据：页面内不得复制共享 base 的品牌色字面量（同一语义一个 owner）。
    NO_LOCAL_BASE=0
    for f in "$PAY_SRC" "$RETURN_SRC"; do
      c="$(grep -c '#C21838' "$f" 2>/dev/null || true)"
      NO_LOCAL_BASE=$((NO_LOCAL_BASE + ${c:-0}))
    done
    printf 'LOCAL_BASE_LITERALS=%s\n' "$NO_LOCAL_BASE"

    emit PAY_NOTICE_SITES "$(log_token PAY_NOTICE_SITES "$WORK/vitest.clean.log" 0)"
    emit PAY_BRANCH_DISTINCT "$(log_token PAY_BRANCH_DISTINCT "$WORK/vitest.clean.log" 0)"
    emit PAY_FONT_13 "$(log_token PAY_FONT_13 "$WORK/vitest.clean.log" 0)"
    emit PAY_LINE_20 "$(log_token PAY_LINE_20 "$WORK/vitest.clean.log" 0)"
    emit PAY_COLOR_BRAND "$(log_token PAY_COLOR_BRAND "$WORK/vitest.clean.log" 0)"
    emit PAY_WEIGHT_500 "$(log_token PAY_WEIGHT_500 "$WORK/vitest.clean.log" 0)"
    emit PAY_ALIGN_LEFT "$(log_token PAY_ALIGN_LEFT "$WORK/vitest.clean.log" 0)"
    emit RETURN_NOTICE_SITES "$(log_token RETURN_NOTICE_SITES "$WORK/vitest.clean.log" 0)"
    emit RETURN_FONT_13 "$(log_token RETURN_FONT_13 "$WORK/vitest.clean.log" 0)"
    emit RETURN_LINE_20 "$(log_token RETURN_LINE_20 "$WORK/vitest.clean.log" 0)"
    emit RETURN_COLOR_BRAND "$(log_token RETURN_COLOR_BRAND "$WORK/vitest.clean.log" 0)"
    emit RETURN_WEIGHT_500 "$(log_token RETURN_WEIGHT_500 "$WORK/vitest.clean.log" 0)"
    emit RETURN_GAP_ZERO "$(log_token RETURN_GAP_ZERO "$WORK/vitest.clean.log" 0)"
    emit SHARED_BASE_SAME "$(log_token SHARED_BASE_SAME "$WORK/vitest.clean.log" 0)"
    emit NO_LOCAL_BASE "$NO_LOCAL_BASE"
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
      emit RETURN_OLD_CLASS_SIG 0
      emit NATIVE_HTML_TAGS 0
      emit FORBIDDEN_CLASS_ADDED 0
    else
      DIST_ABS="$(cd "$DIST" && pwd)"
      DIST="$DIST_ABS" python3 "$PROBE_PY" > "$WORK/probe.log" 2>&1
      PROBE_EXIT=$?
      cat "$WORK/probe.log"
      emit PRODUCT_NOTICE_BASE "$(log_token PRODUCT_NOTICE_BASE "$WORK/probe.log" 0)"
      emit PROBE_SELFTEST "$(log_token PROBE_SELFTEST "$WORK/probe.log" 0)"
      if [ "$PROBE_EXIT" -ne 0 ]; then
        echo "PROBE: shared notice base not found in weapp artifact (exit=$PROBE_EXIT)" >&2
      fi

      # 归还页旧 Tailwind class 串必须从产物中消失（该串逐字唯一，改后不应残留）。
      OLD_CLASS_SIG_FILES="$(grep -rlF -- 'block text-red-500 font-medium leading-relaxed' "$DIST_ABS" 2>/dev/null || true)"
      if [ -z "$OLD_CLASS_SIG_FILES" ]; then
        emit RETURN_OLD_CLASS_SIG 0
      else
        printf '%s\n' "$OLD_CLASS_SIG_FILES"
        emit RETURN_OLD_CLASS_SIG "$(printf '%s\n' "$OLD_CLASS_SIG_FILES" | wc -l | tr -d ' ')"
      fi

      # weapp 可达路径不得出现原生 HTML 交互/媒体标签（base.wxml 是运行时基座，排除）。
      NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST_ABS" \
        --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
      if [ -z "$NATIVE_HITS" ]; then
        emit NATIVE_HTML_TAGS 0
      else
        printf '%s\n' "$NATIVE_HITS"
        emit NATIVE_HTML_TAGS "$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')"
      fi
    fi

    # fix commit 新增行不得引入 weapp 禁区类（D5：只允许内联 style）。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    ADDED="$(git diff "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" -- "$PAY_SRC" "$RETURN_SRC" 2>/dev/null \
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
    # 内容锚定 `### 2.22 ` 段（不引用行号，行号会漂移）；再切出协议提示段与样式段。
    python3 - "$UI_DOC" "$WORK" <<'PY'
import re
import sys
import pathlib

doc = pathlib.Path(sys.argv[1])
work = pathlib.Path(sys.argv[2])
text = doc.read_text(encoding='utf-8')
m = re.search(r'^### 2\.22[ \t].*$', text, re.M)
if not m:
    work.joinpath('section.txt').write_text('MISSING_SECTION_2_22')
    work.joinpath('protocol.txt').write_text('')
    work.joinpath('style.txt').write_text('')
    print('MISSING_SECTION_2_22')
    sys.exit(0)
rest = text[m.end():]
nxt = re.search(r'^### ', rest, re.M)
section = rest[:nxt.start()] if nxt else rest

pm = section.find('**下单页协议提示（#2273）**')
sm = section.find('**样式**', pm if pm != -1 else 0)
protocol = section[pm:sm] if (pm != -1 and sm != -1) else ''
style = ''
if sm != -1:
    para_end = section.find('\n\n', sm)
    style = section[sm:para_end if para_end != -1 else len(section)]

work.joinpath('section.txt').write_text(section)
work.joinpath('protocol.txt').write_text(protocol)
work.joinpath('style.txt').write_text(style)
print(f"SECTION_CHARS={len(section)}")
print(f"PROTOCOL_CHARS={len(protocol)}")
print(f"STYLE_CHARS={len(style)}")
PY

    SECTION="$(cat "$WORK/section.txt")"
    PROTOCOL="$(cat "$WORK/protocol.txt")"
    STYLE="$(cat "$WORK/style.txt")"

    # #3081 R3 的协议提示段口径（五项 + 共享常量文件名）不得回归。
    UI_NOTICE_3081_SPEC=0
    spec_hits=0
    for needle in '13px' '字重 500' '行高 20px' '#C21838' '下外边距 8px'; do
      if printf '%s' "$PROTOCOL" | grep -Fq -- "$needle"; then spec_hits=$((spec_hits + 1)); fi
    done
    if [ "$spec_hits" -eq 5 ] && printf '%s' "$PROTOCOL" | grep -Fq -- 'noticeStyles.mjs'; then
      UI_NOTICE_3081_SPEC=1
    fi
    echo "# $UI_DOC protocol-notice markers: $spec_hits/5 (+noticeStyles.mjs)"

    # #3081 R3 的样式段口径（共享 base 首行四项）不得回归。
    UI_NOTICE_3081_COMPAT=0
    compat_hits=0
    for needle in 'noticeStyles.mjs' '共用' '仅对齐' '13px / 500 / `20px` / `#C21838`'; do
      if printf '%s' "$STYLE" | grep -Fq -- "$needle"; then compat_hits=$((compat_hits + 1)); fi
    done
    if [ "$compat_hits" -eq 4 ]; then UI_NOTICE_3081_COMPAT=1; fi
    echo "# $UI_DOC style-paragraph markers: $compat_hits/4"

    # 两个新增收敛面必须写进 §2.22。
    UI_PAYMENT_SURFACE=0
    if printf '%s' "$SECTION" | grep -Fq -- 'pages-weapp/payment/Payment.jsx'; then UI_PAYMENT_SURFACE=1; fi
    UI_RETURN_SURFACE=0
    if printf '%s' "$SECTION" | grep -Fq -- 'pages/ReturnConfirm.jsx'; then UI_RETURN_SURFACE=1; fi

    # 旧红口径不得在 §2.22 复活（含旧「12px 常规字重…区分」口径）。
    UI_SECTION_NO_OLD_RED=1
    if printf '%s' "$SECTION" | grep -Fq -- 'text-red-500'; then UI_SECTION_NO_OLD_RED=0; fi
    if printf '%s' "$SECTION" | grep -Fq -- '#ef4444'; then UI_SECTION_NO_OLD_RED=0; fi
    if printf '%s' "$SECTION" | grep -Fq -- '12px 常规字重，与物流费提醒的 13px 中等字重区分'; then UI_SECTION_NO_OLD_RED=0; fi

    emit UI_NOTICE_3081_SPEC "$UI_NOTICE_3081_SPEC"
    emit UI_NOTICE_3081_COMPAT "$UI_NOTICE_3081_COMPAT"
    emit UI_PAYMENT_SURFACE "$UI_PAYMENT_SURFACE"
    emit UI_RETURN_SURFACE "$UI_RETURN_SURFACE"
    emit UI_SECTION_NO_OLD_RED "$UI_SECTION_NO_OLD_RED"

    DOCS_EXIT=1
    if [ "$UI_NOTICE_3081_SPEC" = "1" ] && [ "$UI_NOTICE_3081_COMPAT" = "1" ] \
      && [ "$UI_PAYMENT_SURFACE" = "1" ] && [ "$UI_RETURN_SURFACE" = "1" ] \
      && [ "$UI_SECTION_NO_OLD_RED" = "1" ]; then
      DOCS_EXIT=0
    fi
    emit DOCS_EXIT "$DOCS_EXIT"
    ;;

  r4)
    REGRESSION_TESTS=(
      scripts/page-smoke/smoke.test.jsx
      scripts/page-smoke/checkout-notice-styles-3081.test.jsx
    )
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit REGRESSION_FILES 0
      emit REGRESSION_EXIT 2
      emit REGRESSION_UNCHANGED 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi

    REGRESSION_FILES=0
    REGRESSION_EXIT=0
    for t in "${REGRESSION_TESTS[@]}"; do
      if [ -f "frontend-mobile/$t" ]; then REGRESSION_FILES=$((REGRESSION_FILES + 1)); fi
      run_vitest "$WORK/vitest.log" "$t"
      rc=$?
      strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
      echo "# $t exit=$rc"
      grep -E "^(Tests |Test Files |not ok|FAIL)" "$WORK/vitest.clean.log" | tail -5
      if [ "$rc" -ne 0 ]; then
        REGRESSION_EXIT="$rc"
        echo "--- vitest output (tail): $t ---" >&2
        tail -30 "$WORK/vitest.clean.log" >&2
      fi
    done

    # 验收规则不得随实现一起改：这两份既有用例必须不在 fix commit 的改动集合里。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    CHANGED="$(git diff --name-only "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" 2>/dev/null || true)"
    REGRESSION_UNCHANGED=1
    for t in "${REGRESSION_TESTS[@]}"; do
      if printf '%s\n' "$CHANGED" | grep -Fxq -- "frontend-mobile/$t"; then
        echo "REGRESSION_FILE_MODIFIED=$t"
        REGRESSION_UNCHANGED=0
      fi
    done

    emit REGRESSION_FILES "$REGRESSION_FILES"
    emit REGRESSION_EXIT "$REGRESSION_EXIT"
    emit REGRESSION_UNCHANGED "$REGRESSION_UNCHANGED"
    ;;

  r5)
    LINT_FILES=(
      src/pages-weapp/payment/Payment.jsx
      src/pages/ReturnConfirm.jsx
      scripts/page-smoke/payment-return-notice-3084.test.jsx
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
        scripts/page-smoke/payment-return-notice-3084.test.jsx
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
