#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2735.sh — 证据生成器（#2735 购物车「已被租出」覆盖标签居中）
#
# 行定义（Accepted Plan #2735 r2 / Decision Lock D1–D8）：
#   r1  覆盖标签块级居中渲染断言 + 旧形态负例   → docs/evidence/2735/R1-render-center.txt
#   r2  勾选框禁用语义回归（既有 #2616 用例）    → docs/evidence/2735/R2-checkbox-regression.txt
#   r3  weapp 产物探针（页面 JS 居中/旧形态消失/自证伪/原生标签/禁区类）
#                                              → docs/evidence/2735/R3-weapp-artifact.txt
#   r4  ui.md §2.7 文档口径断言                → docs/evidence/2735/R4-docs.txt
#
# 用法：bash scripts/verify-2735.sh <r1|r2|r3|r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e04cdf0a61737ca670c502c9d96fe5e76bb2c536"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2735
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22：Taro v4 在 v24 下报 module is not defined；本仓约定 v22。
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

CART_SRC="frontend-mobile/src/pages/Cart.jsx"
CHECKBOX_TEST="frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx"
LABEL_TEST="frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx"
UI_DOC="docs/spec/ui/ui.md"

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

run_vitest() { # test-file logfile
  local test_file=$1 out=$2
  ( cd frontend-mobile && heavy npx vitest run --config vitest.config.js "$test_file" --reporter=verbose ) > "$out" 2>&1
  echo $?
}

# 页面产物 JS 的结构化探针（锚点 + 首个 `}` 截断；禁止整文件 grep——
# 页头「购物车」标题等其它元素已含 textAlign:center，整文件 grep 会恒真）。
PROBE_PY="$(mktemp "$HOME/.cache/verify-$ISSUE-probe-XXXXXX.py")" || exit 2
cat > "$PROBE_PY" <<'PROBE_PY_EOF'
import os
import re

ANCHOR = 'position:"absolute",left:0,right:0,bottom:0,backgroundColor:"rgba(0,0,0,0.55)"'
INLINE_START = 'style:{color:"#fff",fontSize:9'
LABEL_ESCAPED = '\\u5df2\\u88ab\\u79df\\u51fa'
LABEL_PLAIN = '已被租出'


def probe(src):
    """(标签字面量存在, 覆盖容器 style 含 textAlign:center, 子 Text style 仍含 textAlign)"""
    label = (LABEL_PLAIN in src) or (LABEL_ESCAPED in src)
    overlay_centered = False
    idx = src.find(ANCHOR)
    if idx != -1:
        start = idx + len(ANCHOR)
        end = src.find('}', start)
        frag = src[start:end if end != -1 else len(src)]
        overlay_centered = re.search(r'textAlign\s*:\s*"center"', frag) is not None
    inline_align = False
    istart = src.find(INLINE_START)
    if istart != -1:
        iend = src.find('}', istart)
        ifrag = src[istart:iend if iend != -1 else len(src)]
        inline_align = 'textAlign' in ifrag
    return label, overlay_centered, inline_align


cart_js = os.environ['CART_JS']
src = open(cart_js, encoding='utf-8', errors='replace').read()
label, overlay, inline = probe(src)
print(f"PRODUCT_LABEL_PRESENT={1 if label else 0}")
print(f"PRODUCT_OVERLAY_CENTER={1 if overlay else 0}")
print(f"PRODUCT_INLINE_ALIGN_REMOVED={1 if not inline else 0}")

# 探针自证伪：修前形态（容器无 textAlign + 子 Text 有 textAlign）必须被判「未居中且未移除」。
OLD_FORM = (
    'style:{position:"absolute",left:0,right:0,bottom:0,backgroundColor:"rgba(0,0,0,0.55)",'
    'paddingVertical:2},children:jsx(TEXT,{style:{color:"#fff",fontSize:9,textAlign:"center",'
    'fontWeight:"bold"},children:"\\u5df2\\u88ab\\u79df\\u51fa"})}'
)
inject_dir = os.path.join(os.environ['REPO_ROOT'], 'tmp', 'verify-2735-inject')
os.makedirs(inject_dir, exist_ok=True)
open(os.path.join(inject_dir, 'old-form.js'), 'w', encoding='utf-8').write(OLD_FORM)
o_label, o_overlay, o_inline = probe(OLD_FORM)
print(f"OLD_FORM_OVERLAY_CENTER={1 if o_overlay else 0}")
print(f"OLD_FORM_INLINE_ALIGN_PRESENT={1 if o_inline else 0}")
print(f"PROBE_SELFTEST_OLD_FORM={1 if (o_label and not o_overlay and o_inline) else 0}")
PROBE_PY_EOF
trap 'rm -f "$LOG" "$PROBE_PY"' EXIT

case "$MODE" in
r1)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R1-render-center.txt"; }
  vitest_rc="$(run_vitest "scripts/page-smoke/cart-rented-out-label-2735.test.jsx" "$LOG")"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "LABEL_TEXT=已被租出" "OVERLAY_TEXT_ALIGN=center" "LABEL_FONT_SIZE=9" \
    "LABEL_FONT_WEIGHT=bold" "AVAILABLE_ROW_NO_LABEL=1" "NAIVE_INLINE_RED=1"
  finish "R1-render-center.txt"
  ;;
r2)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R2-checkbox-regression.txt"; }
  vitest_rc="$(run_vitest "scripts/page-smoke/cart-checkbox-2616.test.jsx" "$LOG")"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1

  if grep -Fq -- "CART_CHECKBOX_DISABLED_NOT_SELECTABLE=1" "$LOG"; then
    echo "DISABLED_CLICK_NO_SELECT=1" >> "$LOG"
  else
    echo "DISABLED_CLICK_NO_SELECT=0" >> "$LOG"; RC=1
  fi

  # D4：既有用例不得被本单改动。
  if git diff --quiet "$FIX_SHA^" "$HEAD_SHA" -- "$CHECKBOX_TEST"; then
    echo "CHECKBOX_TEST_UNCHANGED=1" >> "$LOG"
  else
    echo "CHECKBOX_TEST_UNCHANGED=0" >> "$LOG"; RC=1
  fi
  require_tokens "$LOG" "VITEST_EXIT=0" "DISABLED_CLICK_NO_SELECT=1" "CHECKBOX_TEST_UNCHANGED=1"
  finish "R2-checkbox-regression.txt"
  ;;
r3)
  ensure_frontend_deps || { echo "WEAPP_BUILD_EXIT=1" >> "$LOG"; RC=1; finish "R3-weapp-artifact.txt"; }
  # B4：先删旧产物，构建失败或页面 JS 缺失一律判红（不得复用旧产物）。
  rm -rf frontend-mobile/dist-weapp
  ( cd frontend-mobile && heavy npm run build:weapp ) > "$LOG" 2>&1
  build_rc=$?
  echo "WEAPP_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || { RC=1; finish "R3-weapp-artifact.txt"; }

  DIST="frontend-mobile/dist-weapp"
  CART_JS="$DIST/pages-weapp/cart/index.js"
  if [ ! -f "$CART_JS" ]; then
    echo "CART_PAGE_JS_MISSING=1" >> "$LOG"
    RC=1
  else
    echo "CART_PAGE_JS=$CART_JS" >> "$LOG"
    CART_JS="$CART_JS" REPO_ROOT="$REPO" python3 "$PROBE_PY" >> "$LOG" 2>&1
    probe_rc=$?
    echo "PROBE_EXIT=$probe_rc" >> "$LOG"
    [ "$probe_rc" = "0" ] || RC=1
    require_tokens "$LOG" "PRODUCT_LABEL_PRESENT=1" "PRODUCT_OVERLAY_CENTER=1" \
      "PRODUCT_INLINE_ALIGN_REMOVED=1" "PROBE_SELFTEST_OLD_FORM=1"
  fi

  # 原生 HTML 交互/媒体标签探针（AGENTS.md；weapp 不渲染即缺陷形态）。
  NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
  if [ -z "$NATIVE_HITS" ]; then
    echo "NATIVE_HTML_TAGS=0" >> "$LOG"
  else
    echo "NATIVE_HTML_TAGS=$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$NATIVE_HITS" >> "$LOG"
    RC=1
  fi

  # fix commit 在 Cart.jsx 的新增行不得引入 weapp 禁区类（D1：零新增 className）。
  ADDED="$(git diff "$FIX_SHA^" "$FIX_SHA" -- "$CART_SRC" | grep -E '^\+' | grep -v '^+++' || true)"
  FORBIDDEN="$(printf '%s\n' "$ADDED" | grep -E 'text-\[|space-y|space-x|active:|hover:|focus:|first:|last:|sm:|md:|lg:|bg-[a-z]+-[0-9]+/[0-9]|w-[0-9]+/[0-9]|top-[0-9]+/[0-9]' || true)"
  if [ -z "$FORBIDDEN" ]; then
    echo "FORBIDDEN_CLASS_ADDED=0" >> "$LOG"
  else
    echo "FORBIDDEN_CLASS_ADDED=$(printf '%s\n' "$FORBIDDEN" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$FORBIDDEN" >> "$LOG"
    RC=1
  fi

  require_tokens "$LOG" "WEAPP_BUILD_EXIT=0" "NATIVE_HTML_TAGS=0" "FORBIDDEN_CLASS_ADDED=0"
  finish "R3-weapp-artifact.txt"
  ;;
r4)
  # 只截取 §2.7 购物车页一节，避免整份 ui.md 当证据。
  awk '/^### 2\.7 购物车页/{on=1} on && /^### 2\.8 /{exit} on{print}' "$UI_DOC" > "$LOG"
  RC=0
  if grep -Fq -- "已被租出" "$LOG"; then
    echo "UI_CART_RENTED_LABEL=1" >> "$LOG"
  else
    echo "UI_CART_RENTED_LABEL=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- "块级覆盖容器" "$LOG" && grep -Fq -- "textAlign" "$LOG" && grep -Fq -- "center" "$LOG"; then
    echo "UI_LABEL_CENTER_SPEC=1" >> "$LOG"
  else
    echo "UI_LABEL_CENTER_SPEC=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- "字号" "$LOG" && grep -Fq -- "9" "$LOG" && grep -Fq -- "#fff" "$LOG" && grep -Fq -- "bold" "$LOG"; then
    echo "UI_LABEL_STYLE_KEPT=1" >> "$LOG"
  else
    echo "UI_LABEL_STYLE_KEPT=0" >> "$LOG"; RC=1
  fi
  echo "DOCS_EXIT=$RC" >> "$LOG"
  require_tokens "$LOG" "DOCS_EXIT=0" "UI_CART_RENTED_LABEL=1" "UI_LABEL_CENTER_SPEC=1" "UI_LABEL_STYLE_KEPT=1"
  finish "R4-docs.txt"
  ;;
esac
