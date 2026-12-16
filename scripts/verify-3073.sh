#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3073.sh — evidence runner for #3073
#   购物车空态「购物车还是空的 / 去逛逛」未水平居中（weapp）
#
# 用法：bash scripts/verify-3073.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3073/R1-render-center.txt
#       jsdom 真实 `render(` + `fireEvent`：空态容器 border-box、主文案块级居中、
#       行动链接满宽居中 + inline-block 保下划线、点击回首页、非空车负例、旧形态自证伪
#       → CART_EMPTY_* / VITEST_EXIT
#   r2  docs/evidence/3073/R2-weapp-artifact.txt
#       `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`，对 cart 页面编译产物做
#       锚点窗口探针（三处显式样式存活 + 旧形态自证伪 + 原生标签 0 + 新增禁区类 0）
#       → WEAPP_BUILD_EXIT / PRODUCT_EMPTY_* / PROBE_SELFTEST_OLD_FORM / NATIVE_HTML_TAGS
#         / FORBIDDEN_CLASS_ADDED
#   r3  docs/evidence/3073/R3-docs.txt
#       `docs/spec/ui/ui.md` §2.7 空购物车视觉规范口径（块级居中 / border-box /
#       链接 inline-block / 两端同源 / 文案与点击不变）→ UI_CART_EMPTY_* / DOCS_EXIT
#   r4  docs/evidence/3073/R4-cart-regression.txt
#       既有 4 个 cart 冒烟用例回归（checkbox / header / item-nav / rented-label），
#       且这 4 个文件未被本单改动 → CART_REGRESSION_*
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / npm run build:weapp）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担；
#     `npm run build:weapp` 是 r2 的必要证据命令，在本单执行。
#
# 产物生成顺序（重要）：r2 最慢（weapp 构建），但 `verify_lib_finish` 会对账**全部**合同行，
# 因此在其余三份产物落盘之前先跑 r2 会得 RESULT: FAIL。推荐顺序：
#   r1 → r3 → r4 → r2（此时四份产物齐备，r2 判绿）→ 再跑 r1 → r3 → r4（幂等重写为 PASS）。
# 四份产物齐备后任意模式重跑均判绿，且每个模式只做一次重命令。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="82624a099a36ab2c5e93e63a317879b6c79f083f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3073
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

# run_vitest <test-file-or-empty> <log> — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local target="$1" log="$2"
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found" > "$log"
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    # shellcheck disable=SC2086
    heavy ./node_modules/.bin/vitest run --config vitest.config.js $target --reporter=verbose
  ) > "$log" 2>&1
}

# ---------------------------------------------------------------------------
# r2 探针：锚点 + 窗口截断（禁止整文件 grep —— 页头「购物车」标题等其他元素
# 也含 textAlign:"center"，整文件 grep 恒真，探针会失去可证伪性）。
# ---------------------------------------------------------------------------
PROBE_PY="$WORK/probe.py"
cat > "$PROBE_PY" <<'PROBE_PY_EOF'
import os
import re


def window(src, anchor, span=420, exact_tail=False):
    """锚点之后的窗口（首个 `}` 截断，避免跨元素误命中）。"""
    pos = -1
    if exact_tail:
        m = re.search(re.escape(anchor) + r'(?![A-Za-z0-9_-])', src)
        if m:
            pos = m.start()
    else:
        pos = src.find(anchor)
    if pos == -1:
        return ''
    start = pos + len(anchor)
    end = src.find('}', start)
    frag = src[start:end if end != -1 else len(src)]
    return frag[:span]


def probe(src):
    """三处显式样式是否同时存活（容器 border-box / 主文案块级居中 / 行动块居中）。"""
    title = window(src, '"data-testid":"cart-empty-title"')
    action = window(src, '"data-testid":"cart-empty-action"')
    container = window(src, '"data-testid":"cart-empty"', exact_tail=True)
    title_block = re.search(r'display\s*:\s*"block"', title) is not None
    title_center = re.search(r'textAlign\s*:\s*"center"', title) is not None
    title_width = re.search(r'width\s*:\s*"100%"', title) is not None
    action_center = re.search(r'textAlign\s*:\s*"center"', action) is not None
    box_sizing = re.search(r'boxSizing\s*:\s*"border-box"', container) is not None
    return title_block, title_center, title_width, action_center, box_sizing


cart_js = os.environ['CART_JS']
src = open(cart_js, encoding='utf-8', errors='replace').read()
t_block, t_center, t_width, a_center, box = probe(src)

# 文案存活（编译产物把中文转义为 \uXXXX，两种形态都算命中）。
label_title = ('\\u8d2d\\u7269\\u8f66\\u8fd8\\u662f\\u7a7a\\u7684' in src) or ('购物车还是空的' in src)
label_action = ('\\u53bb\\u901b\\u901b' in src) or ('去逛逛' in src)

print(f"PRODUCT_TITLE_PRESENT={1 if label_title else 0}")
print(f"PRODUCT_ACTION_PRESENT={1 if label_action else 0}")
print(f"PRODUCT_EMPTY_TITLE_BLOCK={1 if t_block else 0}")
print(f"PRODUCT_EMPTY_TITLE_CENTER={1 if (t_center and t_width) else 0}")
print(f"PRODUCT_EMPTY_ACTION_CENTER={1 if a_center else 0}")
print(f"PRODUCT_EMPTY_BOX_SIZING={1 if box else 0}")

# 探针自证伪 A：把同一组锚点的 style 裁回修前形态（无 boxSizing / 内联 Text 无 display·
# width·textAlign / 行动块无外层居中容器）→ 上述断言必须全部判 0。
OLD_FORM = (
    '(0,y.jsxs)(m.Ss,{"data-testid":"cart-empty",'
    'className:"w-full flex flex-col items-center justify-center pt-24 px-6",style:{gap:16},'
    'children:["x"]}),'
    '(0,y.jsx)(m.EY,{"data-testid":"cart-empty-title",'
    'className:"text-zinc-500 text-lg font-medium tracking-wide",children:"y"}),'
    '(0,y.jsx)(m.EY,{"data-testid":"cart-empty-action",onClick:G,children:"z"})'
)
o_block, o_center, o_width, o_action, o_box = probe(OLD_FORM)
print(f"OLD_FORM_EMPTY_TITLE_BLOCK={1 if o_block else 0}")
print(f"OLD_FORM_EMPTY_BOX_SIZING={1 if o_box else 0}")
selftest = (not o_block) and (not o_center) and (not o_width) and (not o_action) and (not o_box)
print(f"PROBE_SELFTEST_OLD_FORM={1 if selftest else 0}")

# 探针自证伪 B：整文件 grep 对「修前 / 修后」同样命中（页头标题已含 textAlign:center），
# 证明这里必须用锚点窗口而不是整文件 → 只有 1 才说明窗口化有必要。
whole_file_tautology = 1 if re.search(r'textAlign\s*:\s*"center"', src) else 0
print(f"PROBE_WHOLEFILE_TAUTOLOGY={whole_file_tautology}")
PROBE_PY_EOF

case "$MODE" in
  r1)
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      for t in CART_EMPTY_PRESENT CART_EMPTY_TITLE_BLOCK CART_EMPTY_TITLE_CENTER \
               CART_EMPTY_BOX_SIZING CART_EMPTY_ACTION_CENTER CART_EMPTY_LINK_UNDERLINE \
               CART_EMPTY_GO_SHOP_NAV CART_EMPTY_HIDDEN_WHEN_NONEMPTY CART_EMPTY_NAIVE_RED; do
        emit "$t" 0
      done
      emit VITEST_EXIT 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "scripts/page-smoke/cart-empty-state-3073.test.jsx" "$WORK/vitest.log"
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(CART_EMPTY_|not ok|FAIL| ✓| ✗|Tests )" "$WORK/vitest.clean.log" | tail -20

    emit CART_EMPTY_PRESENT "$(log_token CART_EMPTY_PRESENT "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_TITLE_BLOCK "$(log_token CART_EMPTY_TITLE_BLOCK "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_TITLE_CENTER "$(log_token CART_EMPTY_TITLE_CENTER "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_BOX_SIZING "$(log_token CART_EMPTY_BOX_SIZING "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_ACTION_CENTER "$(log_token CART_EMPTY_ACTION_CENTER "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_LINK_UNDERLINE "$(log_token CART_EMPTY_LINK_UNDERLINE "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_GO_SHOP_NAV "$(log_token CART_EMPTY_GO_SHOP_NAV "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_HIDDEN_WHEN_NONEMPTY "$(log_token CART_EMPTY_HIDDEN_WHEN_NONEMPTY "$WORK/vitest.clean.log" 0)"
    emit CART_EMPTY_NAIVE_RED "$(log_token CART_EMPTY_NAIVE_RED "$WORK/vitest.clean.log" 0)"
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

    CART_JS="$DIST/pages-weapp/cart/index.js"
    if [ ! -f "$CART_JS" ]; then
      echo "MISSING_ARTIFACT: $CART_JS" >&2
      emit PRODUCT_EMPTY_TITLE_CENTER 0
      emit PRODUCT_EMPTY_TITLE_BLOCK 0
      emit PRODUCT_EMPTY_ACTION_CENTER 0
      emit PRODUCT_EMPTY_BOX_SIZING 0
      emit PROBE_SELFTEST_OLD_FORM 0
    else
      CART_JS="$CART_JS" python3 "$PROBE_PY" > "$WORK/probe.log" 2>&1
      PROBE_EXIT=$?
      cat "$WORK/probe.log"
      if [ "$PROBE_EXIT" -ne 0 ]; then
        echo "MISSING_INFRA: probe failed (exit=$PROBE_EXIT)" >&2
        emit PRODUCT_EMPTY_TITLE_CENTER 0
        emit PRODUCT_EMPTY_TITLE_BLOCK 0
        emit PRODUCT_EMPTY_ACTION_CENTER 0
        emit PRODUCT_EMPTY_BOX_SIZING 0
        emit PROBE_SELFTEST_OLD_FORM 0
      else
        emit PRODUCT_EMPTY_TITLE_CENTER "$(log_token PRODUCT_EMPTY_TITLE_CENTER "$WORK/probe.log" 0)"
        emit PRODUCT_EMPTY_TITLE_BLOCK "$(log_token PRODUCT_EMPTY_TITLE_BLOCK "$WORK/probe.log" 0)"
        emit PRODUCT_EMPTY_ACTION_CENTER "$(log_token PRODUCT_EMPTY_ACTION_CENTER "$WORK/probe.log" 0)"
        emit PRODUCT_EMPTY_BOX_SIZING "$(log_token PRODUCT_EMPTY_BOX_SIZING "$WORK/probe.log" 0)"
        emit PROBE_SELFTEST_OLD_FORM "$(log_token PROBE_SELFTEST_OLD_FORM "$WORK/probe.log" 0)"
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

    # fix commit 在 Cart.jsx 的新增行不得引入 weapp 禁区类（D4：不改 className）。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    ADDED="$(git diff "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" -- frontend-mobile/src/pages/Cart.jsx 2>/dev/null \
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
    # 只截取 §2.7 购物车页一节，避免把整份 ui.md 当证据。
    awk '/^### 2\.7 购物车页/{on=1} on && /^### 2\.8 /{exit} on{print}' "$UI_DOC" > "$WORK/section.md"
    cat "$WORK/section.md"

    UI_CART_EMPTY_SPEC=0
    if grep -Fq -- '空购物车视觉规范' "$WORK/section.md" && grep -Fq -- '（#3073' "$WORK/section.md"; then
      UI_CART_EMPTY_SPEC=1
    fi

    # 块级居中口径：同轴居中 + 块级盒三件套 + 「不得只依赖 items-center」。
    CENTER_HITS=0
    for needle in '同轴居中' 'display:block' 'width:100%' 'textAlign:center' '不得'; do
      if grep -Fq -- "$needle" "$WORK/section.md"; then CENTER_HITS=$((CENTER_HITS + 1)); fi
    done
    UI_CART_EMPTY_CENTER=0
    if [ "$CENTER_HITS" -eq 5 ] && grep -Fq -- 'items-center' "$WORK/section.md"; then UI_CART_EMPTY_CENTER=1; fi
    echo "# $UI_DOC empty-title block-center markers: $CENTER_HITS/5"

    # 平台口径：H5 / weapp 同源 + border-box + 链接 inline-block 保下划线 + 文案与点击不变。
    PARITY_HITS=0
    for needle in 'H5 与 weapp 同源' 'border-box' 'inline-block' '点击行为'; do
      if grep -Fq -- "$needle" "$WORK/section.md"; then PARITY_HITS=$((PARITY_HITS + 1)); fi
    done
    UI_CART_EMPTY_PARITY=0
    [ "$PARITY_HITS" -eq 4 ] && UI_CART_EMPTY_PARITY=1
    echo "# $UI_DOC empty-state parity markers: $PARITY_HITS/4"

    emit UI_CART_EMPTY_SPEC "$UI_CART_EMPTY_SPEC"
    emit UI_CART_EMPTY_CENTER "$UI_CART_EMPTY_CENTER"
    emit UI_CART_EMPTY_PARITY "$UI_CART_EMPTY_PARITY"
    DOCS_EXIT=1
    if [ "$UI_CART_EMPTY_SPEC" = "1" ] && [ "$UI_CART_EMPTY_CENTER" = "1" ] && [ "$UI_CART_EMPTY_PARITY" = "1" ]; then
      DOCS_EXIT=0
    fi
    emit DOCS_EXIT "$DOCS_EXIT"
    ;;

  r4)
    CART_TESTS=(
      scripts/page-smoke/cart-checkbox-2616.test.jsx
      scripts/page-smoke/cart-header-2616.test.jsx
      scripts/page-smoke/cart-item-nav-2963.test.jsx
      scripts/page-smoke/cart-rented-out-label-2735.test.jsx
    )
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit CART_REGRESSION_FILES 0
      emit CART_REGRESSION_EXIT 2
      emit CART_REGRESSION_UNCHANGED 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "${CART_TESTS[*]}" "$WORK/vitest.log"
    CART_REGRESSION_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(Tests |Test Files |not ok|FAIL)" "$WORK/vitest.clean.log" | tail -10
    if [ "$CART_REGRESSION_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi

    CART_REGRESSION_FILES=0
    for t in "${CART_TESTS[@]}"; do
      if [ -f "frontend-mobile/$t" ]; then CART_REGRESSION_FILES=$((CART_REGRESSION_FILES + 1)); fi
    done

    # 验收规则不得随实现一起改：这 4 个既有用例文件必须不在 fix commit 的改动集合里。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    CHANGED="$(git diff --name-only "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" 2>/dev/null || true)"
    CART_REGRESSION_UNCHANGED=1
    for t in "${CART_TESTS[@]}"; do
      if printf '%s\n' "$CHANGED" | grep -Fxq -- "frontend-mobile/$t"; then
        echo "REGRESSION_FILE_MODIFIED=$t"
        CART_REGRESSION_UNCHANGED=0
      fi
    done

    emit CART_REGRESSION_FILES "$CART_REGRESSION_FILES"
    emit CART_REGRESSION_EXIT "$CART_REGRESSION_EXIT"
    emit CART_REGRESSION_UNCHANGED "$CART_REGRESSION_UNCHANGED"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
