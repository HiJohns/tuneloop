#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3109.sh — evidence runner for #3109
#   购物车「再次显示」重选全部条目：已租出乐器被计入合计（勾选框显示未选）
#
# 用法：bash scripts/verify-3109.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3109/R1-weapp-didshow.txt
#       weapp 形态（platform mock 取 index.weapp + taro-stub 的 Taro.__fireDidShow()）：
#       jsdom 真实 render() + fireEvent —— 再次显示后已租出条目不计入合计/网点小计/
#       「删除所选(N)」，勾选框与合计同口径；再次显示重查库存（离开期间被租走）；
#       全可租回归；修前规则自证伪 → R1_* tokens + R1_VITEST_EXIT
#   r2  docs/evidence/3109/R2-h5-reshow.txt
#       H5 形态（**不 mock platform**，真实 src/platform/browser.js）：
#       visibilitychange / pageshow(persisted) 驱动同一不变量 + renderHook 直测
#       useDidShow 触发计数 + 两处监听与 weapp 钩子复用的静态断言 → R2_* tokens
#   r3  docs/evidence/3109/R3-cart-regression.txt
#       既有 6 个 cart 用例一次 vitest 回归，且断言 fix commit 未改动这 6 个文件
#       （#2616 / #2735 / #2834 / #2963 / #3073 / #2962 语义不回退）
#   r4  docs/evidence/3109/R4-docs-eslint.txt
#       docs/cases/cart.md §已租出乐器 口径（再次显示重查 + 选中集合只含可租 +
#       合计/网点小计/删除所选同口径）+ 3 个变更源文件 ESLint（no-undef 必须 0）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint）经 `~/.config/opencode/scripts/heavy-run.sh`
#     （host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担。
#
# 产物生成顺序（重要）：`verify_lib_finish` 对账**全部**合同行，因此在其余三份产物
# 落盘前先跑会得 RESULT: FAIL。推荐 r4 → r3 → r1 → r2 各落盘一次，再按需重跑即全绿。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="dc9bc084b4f3a7c9089dd40155f3bbb730ba46be"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3109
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
printf 'FIX_REF=%s\n' "$FIX_REF"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# log_token NAME LOG [DEFAULT] — 采集独占一行的 `NAME=<int>`。
# 必须锚定整行：vitest 失败报告会把源码片段（`181| emit('R1_...=1')`）
# 打进日志，宽松匹配会把「测试没跑到」误判成 token=1（红产物假绿）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -E "^[[:space:]]*${name}=[0-9]+[[:space:]]*$" "$file" 2>/dev/null \
    | tail -n 1 | tr -d '[:space:]' | cut -d= -f2)"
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

# run_vitest <log> <test-file>... — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local log="$1"; shift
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

# run_case <log> <token...> -- <test-file>...
# EXIT_TOKEN 覆盖退出码 token 名（默认 VITEST_EXIT）。
run_case() {
  local log="$1"; shift
  local exit_token="${EXIT_TOKEN:-VITEST_EXIT}"
  local tokens=()
  while [ "$1" != "--" ]; do tokens+=("$1"); shift; done
  shift
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    local t
    for t in "${tokens[@]}"; do emit "$t" 2; done
    emit "$exit_token" 2
    return 0
  fi
  run_vitest "$log" "$@"
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E "^[[:space:]]*(Tests |Test Files|FAIL|not ok)" "$log.clean" | tail -10
  local t
  for t in "${tokens[@]}"; do
    emit "$t" "$(log_token "$t" "$log.clean" 0)"
  done
  emit "$exit_token" "$rc"
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -60 "$log.clean" >&2
  fi
  return 0
}

R1_FILE="scripts/page-smoke/cart-didshow-rented-3109.test.jsx"
R2_FILE="scripts/page-smoke/cart-reshow-h5-3109.test.jsx"

case "$MODE" in
  r1)
    EXIT_TOKEN=R1_VITEST_EXIT run_case "$WORK/r1.log" \
      R1_TOTAL_AFTER_SHOW_CENTS R1_GROUP_SUBTOTAL_AFTER_SHOW_CENTS R1_DELETE_SELECTED_COUNT \
      R1_RENTED_CHECKED R1_STALE_FLIP_CENTS R1_STALE_FLIP_LABEL R1_ALL_AVAILABLE_CENTS \
      R1_ALL_AVAILABLE_SELECTED R1_LEGACY_RESELECT_CENTS R1_RENDER_ERRORS \
      -- "$R1_FILE"
    ;;

  r2)
    EXIT_TOKEN=R2_VITEST_EXIT run_case "$WORK/r2.log" \
      R2_TOTAL_AFTER_SHOW_CENTS R2_DELETE_SELECTED_COUNT R2_RENTED_CHECKED \
      R2_H5_VISIBILITY_CALLBACKS R2_H5_PAGESHOW_CALLBACKS R2_RENDER_ERRORS \
      -- "$R2_FILE"

    # ---- 静态接线断言（H5 两个触发器都在，weapp 复用 Taro.useDidShow）----
    BROWSER="frontend-mobile/src/platform/browser.js"
    WEAPP="frontend-mobile/src/platform/index.weapp.js"

    R2_BROWSER_LISTENS_VISIBILITY=0
    if grep -Fq -- "document.addEventListener('visibilitychange'" "$BROWSER" \
      && grep -Fq -- "document.removeEventListener('visibilitychange'" "$BROWSER" \
      && grep -Fq -- "document.visibilityState === 'visible'" "$BROWSER"; then
      R2_BROWSER_LISTENS_VISIBILITY=1
    fi
    echo "BROWSER_VISIBILITY_LISTENER=$R2_BROWSER_LISTENS_VISIBILITY"

    R2_BROWSER_LISTENS_PAGESHOW=0
    if grep -Fq -- "window.addEventListener('pageshow'" "$BROWSER" \
      && grep -Fq -- "window.removeEventListener('pageshow'" "$BROWSER" \
      && grep -Fq -- "event?.persisted" "$BROWSER"; then
      R2_BROWSER_LISTENS_PAGESHOW=1
    fi
    echo "BROWSER_PAGESHOW_LISTENER=$R2_BROWSER_LISTENS_PAGESHOW"

    R2_WEAPP_HOOK_FROM_TARO=0
    if grep -Fq -- 'export const useDidShow = Taro.useDidShow' "$WEAPP"; then
      R2_WEAPP_HOOK_FROM_TARO=1
    fi
    echo "WEAPP_HOOK_FROM_TARO=$R2_WEAPP_HOOK_FROM_TARO"

    emit R2_BROWSER_LISTENS_VISIBILITY "$R2_BROWSER_LISTENS_VISIBILITY"
    emit R2_BROWSER_LISTENS_PAGESHOW "$R2_BROWSER_LISTENS_PAGESHOW"
    emit R2_WEAPP_HOOK_FROM_TARO "$R2_WEAPP_HOOK_FROM_TARO"
    ;;

  r3)
    # 既有 6 个 cart 用例（#2616 / #2735 / #2834 / #2963 / #3073 / #2962）
    REGRESSION_FILES=(
      scripts/page-smoke/cart-checkbox-2616.test.jsx
      scripts/page-smoke/cart-rented-out-label-2735.test.jsx
      scripts/page-smoke/cart-header-2616.test.jsx
      scripts/page-smoke/cart-item-nav-2963.test.jsx
      scripts/page-smoke/cart-empty-state-3073.test.jsx
      scripts/page-smoke/staff-cart-2962.test.jsx
    )
    FOUND=0
    EXISTING=()
    for f in "${REGRESSION_FILES[@]}"; do
      if [ -f "frontend-mobile/$f" ]; then
        FOUND=$((FOUND + 1))
        EXISTING+=("$f")
      else
        echo "MISSING_REGRESSION_FILE=$f" >&2
      fi
    done
    echo "REGRESSION_FILES_FOUND=$FOUND"

    # 退出码 token 名由 EXIT_TOKEN 指定（本行合同是 CART_REGRESSION_EXIT，不是 VITEST_EXIT）
    EXIT_TOKEN=CART_REGRESSION_EXIT run_case "$WORK/r3.log" -- "${EXISTING[@]}"
    emit CART_REGRESSION_FILES "$FOUND"

    # 验收规则独立性：fix commit 不得改动这 6 个既有用例。
    CART_REGRESSION_UNCHANGED=1
    if ! git diff --name-only "${FIX_REF}^" "$FIX_REF" > "$WORK/fixdiff.txt" 2>/dev/null; then
      echo "CANNOT_DIFF_FIX_COMMIT=$FIX_REF" >&2
      CART_REGRESSION_UNCHANGED=0
    else
      sed 's/^/CHANGED_IN_FIX=/' "$WORK/fixdiff.txt"
      for f in "${REGRESSION_FILES[@]}"; do
        if grep -Fxq -- "frontend-mobile/$f" "$WORK/fixdiff.txt"; then
          echo "REGRESSION_FILE_MODIFIED_IN_FIX=$f" >&2
          CART_REGRESSION_UNCHANGED=0
        fi
      done
    fi
    emit CART_REGRESSION_UNCHANGED "$CART_REGRESSION_UNCHANGED"
    ;;

  r4)
    CART_DOC="docs/cases/cart.md"

    python3 - "$CART_DOC" > "$WORK/doc.txt" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding='utf-8').read()

start = text.find('### 已租出乐器')
if start == -1:
    print('DOC_SECTION=0')
    print('DOC_RESHOW_INVARIANT=0')
    print('DOC_SELECTED_SCOPE=0')
    sys.exit(0)
end = text.find('\n### ', start + len('### 已租出乐器'))
section = text[start:end if end != -1 else len(text)]

# 再次显示口径：必须点名 useDidShow 且不再只写「挂载时」
reshow = ('再次显示' in section and 'useDidShow' in section
          and '购物车挂载时逐个查询' not in section)
# 同口径：选中集合只含可租条目 + 合计/网点小计/删除所选同源
scope = ('选中集合' in section and '可租' in section
         and '删除所选' in section and '合计' in section)

print('DOC_SECTION=%d' % (1 if section.strip() else 0))
print('DOC_RESHOW_INVARIANT=%d' % (1 if reshow else 0))
print('DOC_SELECTED_SCOPE=%d' % (1 if scope else 0))
PY
    cat "$WORK/doc.txt"

    LINT_FILES=(
      src/pages/Cart.jsx
      scripts/page-smoke/cart-didshow-rented-3109.test.jsx
      scripts/page-smoke/cart-reshow-h5-3109.test.jsx
    )
    ESLINT_EXIT=0
    LINT_NO_UNDEF=0
    if ! ensure_frontend_deps || [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
      ESLINT_EXIT=2
    else
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env >/dev/null
        heavy ./node_modules/.bin/eslint "${LINT_FILES[@]}"
      ) > "$WORK/eslint.log" 2>&1
      ESLINT_EXIT=$?
      strip_ansi "$WORK/eslint.log" > "$WORK/eslint.clean.log"
      grep -E "problems? \(|no-undef|^✖|^[0-9]+:[0-9]+ +error" "$WORK/eslint.clean.log" | tail -20 || true
      LINT_NO_UNDEF="$(grep -c "no-undef" "$WORK/eslint.clean.log" 2>/dev/null || true)"
      LINT_NO_UNDEF="${LINT_NO_UNDEF:-0}"
    fi
    for f in "${LINT_FILES[@]}"; do
      echo "LINT_FILE=frontend-mobile/$f"
    done

    emit DOC_RESHOW_INVARIANT "$(log_token DOC_RESHOW_INVARIANT "$WORK/doc.txt" 0)"
    emit DOC_SELECTED_SCOPE "$(log_token DOC_SELECTED_SCOPE "$WORK/doc.txt" 0)"
    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
