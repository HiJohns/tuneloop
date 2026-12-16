#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3105.sh — evidence runner for #3105
#   `pending_review` 核身提示条：H5 /checkout + weapp 结算页 + 订单详情两端
#
# 用法：bash scripts/verify-3105.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3105/R1-h5-checkout.txt
#       jsdom 真实 `render(`：H5 `/checkout?id=inst-1`，`/users/me` 桩 pending_review
#       → 长文案 +「查看审核状态」可点跳 `/profile/edit`；该条内无「去核身」；
#         verified 零条；rejected 仍为 #2040 红条 → H5_* tokens + VITEST_EXIT
#   r2  docs/evidence/3105/R2-weapp-checkout.txt
#       同一用例文件的 weapp 两形态（SingleCheckout / BatchCheckout），
#       `env.isMiniProgram=true`（Object.defineProperty 切换，不改产品代码）
#       → 长文案 + 按钮；`Taro.navigateTo('/pages-weapp/profile/edit/index')`；
#         uploaded 仍走既有文案 → WEAPP_* tokens + VITEST_EXIT
#   r3  docs/evidence/3105/R3-order-detail.txt
#       订单详情两端（H5 `/order/order-1` + weapp `/weapp-order-detail?id=order-1`）
#       `status='paid'` + pending_review → 仅短文案、无按钮/长文案；`shipped` 零条
#       → ORDER_* tokens + VITEST_EXIT
#   r4  docs/evidence/3105/R4-doc-lint.txt
#       `docs/spec/ui/ui.md` §2.6.2b 口径 ↔ 组件源码文案一致（静态结构断言）
#       + 变更文件 ESLint（no-undef 必须 0）
#       → DOC_* / SRC_* / ESLINT_EXIT / LINT_NO_UNDEF
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint）经 `~/.config/opencode/scripts/heavy-run.sh`
#     （host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担。
#
# 产物生成顺序（重要）：`verify_lib_finish` 对账**全部**合同行，因此在其余三份产物
# 落盘前先跑会得 RESULT: FAIL。推荐 r1 → r2 → r3 → r4 各落盘一次，再按需重跑即全绿。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="4875a5fa192bd19e7ba9b39d5519427059b8dfea"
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

ISSUE=3105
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

# log_token NAME LOG [DEFAULT] — 采集独占一行的 `NAME=<int>`。
# 必须锚定整行：vitest 失败报告会把源码片段（`186| emit('H5_PENDING_BAR=1')`）
# 打进日志，宽松匹配会把「测试没跑到」误判成 token=1（红产物假绿）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -E "^[[:space:]]*${name}=[0-9]+[[:space:]]*$" "$file" 2>/dev/null \
    | tail -n 1 | tr -d '[:space:]' | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

TEST_FILE="scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx"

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

# run_vitest <log> [test-name-filter] — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local log="$1" filter="${2:-}"
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found" > "$log"
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    if [ -n "$filter" ]; then
      heavy ./node_modules/.bin/vitest run --config vitest.config.js "$TEST_FILE" \
        -t "$filter" --reporter=verbose
    else
      heavy ./node_modules/.bin/vitest run --config vitest.config.js "$TEST_FILE" --reporter=verbose
    fi
  ) > "$log" 2>&1
}

run_render_mode() { # <mode-tag> <token-prefix...>
  local tag="$1"; shift
  local tokens=("$@")
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    local t
    for t in "${tokens[@]}"; do emit "$t" 0; done
    emit VITEST_EXIT 2
    return 0
  fi
  run_vitest "$WORK/vitest.log"
  VITEST_EXIT=$?
  strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"

  local regex="^($(printf '%s|' "${tokens[@]}" | sed 's/|$//')|H5_|WEAPP_|ORDER_|Tests  |Test Files|not ok|FAIL)"
  grep -E "$regex" "$WORK/vitest.clean.log" | tail -40

  local t
  for t in "${tokens[@]}"; do
    emit "$t" "$(log_token "$t" "$WORK/vitest.clean.log" 0)"
  done
  emit VITEST_EXIT "$VITEST_EXIT"
  if [ "$VITEST_EXIT" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -60 "$WORK/vitest.clean.log" >&2
  fi
  echo "# mode=$tag"
}

case "$MODE" in
  r1)
    run_render_mode h5 H5_PENDING_BAR H5_PENDING_TEXT H5_PENDING_ACTION H5_PENDING_NAV \
      H5_PENDING_GOVERIFY_ABSENT H5_VERIFIED_BAR H5_REJECTED_BAR H5_PREFIX_RED \
      H5_RENDER_ERRORS
    ;;

  r2)
    run_render_mode weapp WEAPP_SINGLE_BAR WEAPP_BATCH_BAR WEAPP_PENDING_TEXT \
      WEAPP_PENDING_ACTION WEAPP_PENDING_NAV WEAPP_UPLOADED_BAR WEAPP_PREFIX_RED \
      WEAPP_RENDER_ERRORS
    ;;

  r3)
    run_render_mode order ORDER_H5_BAR ORDER_WEAPP_BAR ORDER_SHORT_TEXT ORDER_NO_LONG_TEXT \
      ORDER_ACTION_ABSENT ORDER_SHIPPED_BAR ORDER_RENDER_ERRORS
    ;;

  r4)
    UI_DOC="docs/spec/ui/ui.md"
    COMPONENT="frontend-mobile/src/components/VerifyWarningBar.jsx"

    # ---- 文档侧：§2.6.2b 表逐行结构断言（内容锚定，不引用会漂移的行号）----
    python3 - "$UI_DOC" > "$WORK/doc.txt" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding='utf-8').read()

start = text.find('#### 2.6.2b')
if start == -1:
    print('DOC_SECTION=0')
    sys.exit(0)
end = text.find('\n#### ', start + len('#### 2.6.2b'))
section = text[start:end if end != -1 else len(text)]
rows = [line for line in section.splitlines() if line.startswith('|')]

def find_row(label_marker, state_marker):
    for row in rows:
        if label_marker in row and state_marker in row:
            return row
    return ''

checkout_pending = find_row('/checkout', 'pending_review')
order_pending = find_row('/order/:id', 'pending_review')
order_shipped = find_row('/order/:id', '已发货')

long_text = '实名认证审核中，请等待审核通过后再下单'
short_text = '实名认证审核中'
action = '查看审核状态'
three_states = [
    '请先完成实名认证与证件上传后才能下单',
    '实名认证审核中，审核通过后才能下单',
    '实名核身审核未通过，请重新采集后下单',
]

print('DOC_SECTION=%d' % (1 if rows else 0))
print('DOC_CHECKOUT_PENDING_ROW=%d' % (1 if (long_text in checkout_pending) else 0))
print('DOC_PENDING_ACTION=%d' % (1 if (action in checkout_pending) else 0))
print('DOC_ORDER_PENDING_ROW=%d' % (1 if (short_text in order_pending and '—' in order_pending) else 0))
print('DOC_THREE_STATES=%d' % (1 if all(t in section for t in three_states) else 0))
# 两端范围：表头下必须有一句同时点名组件与 weapp 结算页（不许只写 H5）。
note = '\n'.join(line for line in section.splitlines() if line.startswith('**实现归属'))
both = ('VerifyWarningBar' in note and 'weapp' in note and '共用' in note)
print('DOC_BOTH_PLATFORMS=%d' % (1 if both else 0))
# 负例自证伪：旧单一旧句必须已从本节消失（否则文档仍是修前口径）。
print('DOC_OLD_SENTENCE_REMOVED=%d' % (1 if '请先完成实名核身，以免影响发货' not in section else 0))
print('CHECKOUT_ROW=%s' % checkout_pending.strip()[:200])
print('ORDER_ROW=%s' % order_pending.strip()[:200])
print('SHIPPED_ROW=%s' % order_shipped.strip()[:200])
PY
    cat "$WORK/doc.txt"
    DOC_TOKENS=(DOC_CHECKOUT_PENDING_ROW DOC_PENDING_ACTION DOC_ORDER_PENDING_ROW \
      DOC_THREE_STATES DOC_BOTH_PLATFORMS)

    # ---- 源码侧：文案与文档逐字一致 + 不再对 pending_review 早退 ----
    SRC_PENDING_TEXT_MATCH=0
    if [ -r "$COMPONENT" ]; then
      src_hits=0
      for needle in \
        "PENDING_REVIEW_TEXT = '实名认证审核中，请等待审核通过后再下单'" \
        "PENDING_REVIEW_SHORT_TEXT = '实名认证审核中'" \
        "PENDING_REVIEW_ACTION = '查看审核状态'"; do
        if grep -Fq -- "$needle" "$COMPONENT" && grep -Fq -- "$(printf '%s' "$needle" | sed "s/^[A-Z_]* = '//; s/'$//")" "$UI_DOC"; then
          src_hits=$((src_hits + 1))
        fi
      done
      [ "$src_hits" -eq 3 ] && SRC_PENDING_TEXT_MATCH=1
      echo "# source/doc matched literals: $src_hits/3"
    else
      echo "MISSING_SOURCE: $COMPONENT" >&2
    fi

    SRC_PENDING_NOT_NULL=0
    if [ -r "$COMPONENT" ] \
      && grep -Fq -- "if (status === 'verified') return null" "$COMPONENT" \
      && ! grep -Fq -- "'verified' || status === 'pending_review'" "$COMPONENT"; then
      SRC_PENDING_NOT_NULL=1
    fi

    # 两份 weapp/H5 订单详情必须显式传 surface="order"（形态隔离的接线证据）。
    SURFACE_ORDER=0
    if grep -Fq -- 'surface="order"' frontend-mobile/src/pages/OrderDetail.jsx \
      && grep -Fq -- 'surface="order"' frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx; then
      SURFACE_ORDER=1
    fi
    echo "SURFACE_ORDER=$SURFACE_ORDER"

    # ---- 变更文件 ESLint（no-undef 必须 0）----
    LINT_FILES=(
      src/components/VerifyWarningBar.jsx
      src/pages/Checkout.jsx
      src/pages/OrderDetail.jsx
      src/pages-weapp/Checkout.jsx
      src/pages-weapp/order-detail/OrderDetail.jsx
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
      # 只回显机器判定所需：退出码、汇总行、no-undef 命中（全量日志留在 tmp/）。
      grep -E "problems? \(|no-undef|^✖|^[0-9]+:[0-9]+ +error" "$WORK/eslint.clean.log" | tail -20 || true
      LINT_NO_UNDEF="$(grep -c "no-undef" "$WORK/eslint.clean.log" 2>/dev/null || true)"
      LINT_NO_UNDEF="${LINT_NO_UNDEF:-0}"
    fi
    for f in "${LINT_FILES[@]}"; do
      echo "LINT_FILE=frontend-mobile/$f"
    done
    echo "SURFACE_ORDER=$SURFACE_ORDER"

    emit DOC_CHECKOUT_PENDING_ROW "$(log_token DOC_CHECKOUT_PENDING_ROW "$WORK/doc.txt" 0)"
    emit DOC_PENDING_ACTION "$(log_token DOC_PENDING_ACTION "$WORK/doc.txt" 0)"
    emit DOC_ORDER_PENDING_ROW "$(log_token DOC_ORDER_PENDING_ROW "$WORK/doc.txt" 0)"
    emit DOC_THREE_STATES "$(log_token DOC_THREE_STATES "$WORK/doc.txt" 0)"
    emit DOC_BOTH_PLATFORMS "$(log_token DOC_BOTH_PLATFORMS "$WORK/doc.txt" 0)"
    emit SRC_PENDING_TEXT_MATCH "$SRC_PENDING_TEXT_MATCH"
    emit SRC_PENDING_NOT_NULL "$SRC_PENDING_NOT_NULL"
    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
