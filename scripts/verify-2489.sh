#!/usr/bin/env bash
# #2489 证据生成器 —— 配置/定价/权限/商户类页面：业务可纠正错误 → 表单内持久提示。
#
# 用法：bash scripts/verify-2489.sh <r1|r2|r3|r4|r5|r6|r8|r9|r10|r11>
#   r1  docs/evidence/2489/R1-inventory.txt   按分支块的判定表（只读扫描）
#   r2  docs/evidence/2489/R2-perm.txt        权限模板页 keep 裁定（KEEP_ROWS=3）
#   r3  docs/evidence/2489/R3-pricing.txt     价格配置页 keep 裁定（KEEP_ROWS=1）
#   r4  docs/evidence/2489/R4-transit.txt     中转网点页 convert（PERSIST_ALERT/CODE_FIRST）
#   r5  docs/evidence/2489/R5-membership.txt  会员等级页 keep 裁定（KEEP_ROWS=2）
#   r6  docs/evidence/2489/R6-merchant.txt    商户管理页 convert（THEME_2459 / NO_FALSE_SUCCESS）
#   r8  docs/evidence/2489/R8-residual.txt    共享件复用与残留（SHARED_REUSE=2 / KEEP_PAGES_NO_ALERT=3）
#   r9  docs/evidence/2489/R9-build-lint.txt  PC 构建 + 定向 eslint
#   r10 docs/evidence/2489/R10-gate.txt       gate 报告 + plan-source + 本单直跑全量 PC 构建
#   r11 docs/evidence/2489/R11-transport.txt  传输层可执行断言（mock 400/409/500）
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="d7626281cf9022b55fe2b7a731aa96a1cd1d18f6"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r8|r9|r10|r11) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r8|r9|r10|r11>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)" || exit 2
cd "$REPO" || exit 2
ISSUE=2489
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ':(exclude)tmp')" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
TREE_LINE="# tree=$HEAD_SHA"

SCAN_BIN="$REPO/scripts/scan-form-toasts-2489.sh"
HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
SRC_DIR="frontend-pc/src"
PAGE_PERM="$SRC_DIR/pages/admin/PermissionManage/index.jsx"
PAGE_PRICING="$SRC_DIR/pages/admin/pricing/MerchantPricingConfig.jsx"
PAGE_TRANSIT="$SRC_DIR/pages/admin/transit/TransitCenter.jsx"
PAGE_MEMBER="$SRC_DIR/pages/System/MembershipLevelsPage.jsx"
PAGE_MERCHANT="$SRC_DIR/pages/MerchantManagement.jsx"
KEEP_PAGES=("$PAGE_PERM" "$PAGE_PRICING" "$PAGE_MEMBER")
BATCH_PAGES=("$PAGE_PERM" "$PAGE_PRICING" "$PAGE_TRANSIT" "$PAGE_MEMBER" "$PAGE_MERCHANT")
BATCH_RELS=(
  "pages/admin/PermissionManage/index.jsx"
  "pages/admin/pricing/MerchantPricingConfig.jsx"
  "pages/admin/transit/TransitCenter.jsx"
  "pages/System/MembershipLevelsPage.jsx"
  "pages/MerchantManagement.jsx"
)

LOG="$REPO/tmp/verify-2489-${MODE}.log"
mkdir -p "$REPO/tmp"
: > "$LOG"
BODY="$OUT_DIR/.body.$$"
: > "$BODY"
trap 'rm -f "$LOG" "$BODY"' EXIT

emit() { printf '%s\n' "$*" | tee -a "$BODY"; }
require() { grep -Fq -- "$1" "$BODY" || { echo "ASSERT_FAIL: missing [$1]" >&2; RC=1; }; }
finish() { # artifact
  local name="$1"
  {
    printf '%s\n%s\n' "$PROV" "$TREE_LINE"
    cat "$BODY"
  } > "$OUT_DIR/$name"
  cat "$OUT_DIR/$name"
  [ "$RC" = "0" ] || return 1
}
RC=0

# 页面是否消费共享件（FormConflictAlert / formConflict 判定器）。
page_shared_uses() { # file
  grep -cE "components/FormConflictAlert|utils/formConflict|isBusinessCorrectableConflict\(|conflictText\(|set[A-Za-z0-9_]*Conflict\(" "$1" 2>/dev/null || true
}
page_alerts() { # file — 本批页面不得自建 Alert 组件/直接渲染 antd Alert
  grep -cE '<Alert|function[[:space:]]+[A-Za-z0-9_]*Alert|const[[:space:]]+[A-Za-z0-9_]*Alert[[:space:]]*=' "$1" 2>/dev/null || true
}
page_code_lists() { # file — 不得复制 rubric code 白名单
  grep -cE '\[[[:space:]]*40002|(===?|==)[[:space:]]*(40002|40004|40005|40900)\b' "$1" 2>/dev/null || true
}

# 扫描输出缓存（r1/r2/r3/r5/r8 复用同一次只读扫描）。
scan_output() {
  [ -s "$REPO/tmp/scan-2489.cache" ] && return 0
  bash "$SCAN_BIN" > "$REPO/tmp/scan-2489.cache" 2>"$REPO/tmp/scan-2489.err"
}
scan_metric() { # key
  scan_output
  sed -n "s/^$1=//p" "$REPO/tmp/scan-2489.cache" | head -1
}
scan_page_keep() { # rel path key
  scan_output
  sed -n "s#^PAGE_KEEP_ROWS=$1=##p" "$REPO/tmp/scan-2489.cache" | head -1
}
scan_rows_for_page() { # rel path
  scan_output
  awk -F'\t' -v p="$1" 'index($1, p ":") == 1' "$REPO/tmp/scan-2489.cache"
}

# CODE_FIRST：每个 conflictText( 写入点都必须由 isBusinessCorrectableConflict( 分支包裹。
code_first_check() { # file
  awk '
    { line[NR] = $0 }
    END {
      ok = 0; bad = 0
      for (i = 1; i <= NR; i++) {
        if (line[i] ~ /conflictText\(/) {
          found = 0
          for (j = (i - 3 < 1 ? 1 : i - 3); j <= i; j++) {
            if (line[j] ~ /isBusinessCorrectableConflict\(/) found = 1
          }
          if (found) ok++; else bad++
        }
      }
      printf "OK=%d BAD=%d\n", ok, bad
    }
  ' "$1"
}

# 页面级不变量（Rev.9 R6）：枚举 `await api.* → message.success` 路径，逐路径给出
# 成功行与其前的 code 守卫行（`code === 20000` 前置 或 `code !== 20000` 早退）。
# 输出：<rel>\t<fn>\t<guard_line>\t<success_line>\t<guarded 0|1>
success_path_rows() { # rel-path...
  python3 - "$@" <<'PY'
import os
import re
import sys

CONST_FN = re.compile(r'^([ \t]*)(?:const|let|var)\s+([A-Za-z0-9_]+)\s*=\s*(.*)$')
PROP_FN = re.compile(r'^([ \t]*)([A-Za-z0-9_]+)\s*[=:]\s*\{?\s*(?:async\s*)?\([^)]*\)\s*=>')
FUNC_FN = re.compile(r'^([ \t]*)function\s+([A-Za-z0-9_]+)')
ARROW_REST = re.compile(r'^(?:async\s*)?(?:\([^)]*\)|[A-Za-z0-9_]+)\s*=>')
NAMED_FUNC_REST = re.compile(r'^(?:async\s+)?function\b')
API_CALL = re.compile(r'await\s+api\.(?:get|post|put|delete|patch)\(')
CODE_GUARD = re.compile(r'(?:\.code|(?<![A-Za-z0-9_])code)\s*(?:!==|===|!=|==)\s*20000\b')
SUCCESS = re.compile(r'message\.success\(')

for rel in sys.argv[1:]:
    path = os.path.join('frontend-pc/src', rel)
    try:
        lines = open(path, encoding='utf-8').read().splitlines()
    except OSError as exc:
        sys.stderr.write('SCANNER_ERROR: %s: %s\n' % (rel, exc))
        sys.exit(2)
    starts = []  # (line_no, name)
    for i, line in enumerate(lines, 1):
        m = CONST_FN.match(line)
        if m and (ARROW_REST.match(m.group(3)) or NAMED_FUNC_REST.match(m.group(3))):
            starts.append((i, m.group(2)))
            continue
        m = PROP_FN.match(line)
        if m:
            starts.append((i, '%s@%d' % (m.group(2), i)))
            continue
        m = FUNC_FN.match(line)
        if m:
            starts.append((i, m.group(2)))
    for idx, line in enumerate(lines, 1):
        if not SUCCESS.search(line):
            continue
        prior = [s for s in starts if s[0] < idx]
        fn_line, fn_name = prior[-1] if prior else (1, 'top')
        api_line = 0
        guard_line = 0
        for j in range(fn_line, idx + 1):
            text = lines[j - 1]
            if API_CALL.search(text):
                api_line = j
            if CODE_GUARD.search(text):
                guard_line = j
        guarded = 1 if (guard_line and (not api_line or guard_line >= api_line)) else 0
        print('%s\t%s\t%d\t%d\t%d' % (rel, fn_name, guard_line, idx, guarded))
PY
}

# Round 9（审计失败项 1）：函数级「无假成功」扫描 —— 成功提示必须出现在
# `resp.code !== 20000` 守卫之后，且该函数只有一个成功出口。
fn_guard_scan() { # file fn-name
  awk -v fn="const $2 = async" '
    index($0, fn) > 0 { infn = 1 }
    infn && /resp\.code !== 20000/ { if (!guard) guard = NR }
    infn && /message\.success\(/ { if (!succ) succ = NR; succn++ }
    infn && /^  };$/ { infn = 0 }
    END { printf "guard=%d success=%d count=%d\n", guard + 0, succ + 0, succn + 0 }
  ' "$1"
}

# Round 9（审计失败项 2，D8）：表单级「字段编辑即清空」接线计数。
clear_on_edit_count() { # file
  grep -cE "onValuesChange=.*Conflict\(''\)" "$1" 2>/dev/null || true
}

# Round 9（审计失败项 1，同类路径对称扫描）：不得再从 `response.data` 取业务载荷
#（#2563 传输层对 400/403/5xx 抛 ApiError，404/409 返回对象，均无 response 中间层）。
err_response_uses() { # file
  grep -cE "(err|error)\.response" "$1" 2>/dev/null || true
}

case "$MODE" in
  r1)
    if ! bash "$SCAN_BIN" > "$REPO/tmp/scan-2489.cache" 2>"$REPO/tmp/scan-2489.err"; then
      echo "ASSERT_FAIL: scanner failed" >&2; cat "$REPO/tmp/scan-2489.err" >&2; RC=1
    fi
    # WINDOW_HEURISTIC=0 的可判定证据：扫描脚本不含固定行窗口回溯。
    if grep -qE '(start|begin|win|window|ctx)[[:space:]]*=[[:space:]]*"?\$\(\([[:space:]]*line[[:space:]]*-[[:space:]]*1?[0-9][[:space:]]*\)\)' "$SCAN_BIN"; then
      emit "WINDOW_HEURISTIC_SOURCE=1"
      echo "ASSERT_FAIL: scanner still uses a fixed line window" >&2; RC=1
    else
      emit "WINDOW_HEURISTIC_SOURCE=0"
    fi
    sed -n '/^--- rows ---/q;p' "$REPO/tmp/scan-2489.cache" | while IFS= read -r l; do emit "$l"; done
    emit "--- rows ---"
    sed -n '/^--- rows ---/,$p' "$REPO/tmp/scan-2489.cache" | sed '1d' | while IFS= read -r l; do emit "$l"; done
    require 'UNCLASSIFIED=0'
    require 'READONLY=1'
    require 'DB_WRITES=0'
    require 'WINDOW_HEURISTIC=0'
    require 'WINDOW_HEURISTIC_SOURCE=0'
    [ "$(scan_metric SCAN_ROWS)" -gt 0 ] || { echo "ASSERT_FAIL: SCAN_ROWS=0" >&2; RC=1; }
    finish R1-inventory.txt || RC=1
    ;;

  r2)
    keep_n="$(scan_page_keep pages/admin/PermissionManage/index.jsx)"
    used="$(page_shared_uses "$PAGE_PERM")"
    emit "PAGE=pages/admin/PermissionManage/index.jsx"
    emit "KEEP_ROWS=${keep_n:-0}"
    emit "SHARED_USES=$used"
    emit "FALSE_CONVERT=$([ "${used:-0}" = "0" ] && echo 0 || echo 1)"
    emit "PERSIST_ALERT_UNUSED=$([ "${used:-0}" = "0" ] && echo 1 || echo 0)"
    emit "LOCAL_ALERT_DUP=$(page_alerts "$PAGE_PERM")"
    emit "LOCAL_CODE_LIST=$(page_code_lists "$PAGE_PERM")"
    emit "--- rows ---"
    scan_rows_for_page pages/admin/PermissionManage/index.jsx | sed 's/^/ROW /' | while IFS= read -r l; do emit "$l"; done
    nonkeep="$(scan_rows_for_page pages/admin/PermissionManage/index.jsx | grep -cv 'tier=keep:instant' || true)"
    emit "NON_KEEP_ROWS=${nonkeep:-0}"
    require "KEEP_ROWS=${keep_n:-0}"
    [ "${keep_n:-0}" = "3" ] || { echo "ASSERT_FAIL: KEEP_ROWS!=3" >&2; RC=1; }
    [ "${used:-0}" = "0" ] || { echo "ASSERT_FAIL: keep page consumes shared alert (false convert)" >&2; RC=1; }
    [ "${nonkeep:-0}" = "0" ] || { echo "ASSERT_FAIL: keep page still has non-keep rows" >&2; RC=1; }
    finish R2-perm.txt || RC=1
    ;;

  r3)
    keep_n="$(scan_page_keep pages/admin/pricing/MerchantPricingConfig.jsx)"
    used="$(page_shared_uses "$PAGE_PRICING")"
    emit "PAGE=pages/admin/pricing/MerchantPricingConfig.jsx"
    emit "KEEP_ROWS=${keep_n:-0}"
    emit "SHARED_USES=$used"
    emit "FALSE_CONVERT=$([ "${used:-0}" = "0" ] && echo 0 || echo 1)"
    emit "PERSIST_ALERT_UNUSED=$([ "${used:-0}" = "0" ] && echo 1 || echo 0)"
    emit "LOCAL_ALERT_DUP=$(page_alerts "$PAGE_PRICING")"
    emit "LOCAL_CODE_LIST=$(page_code_lists "$PAGE_PRICING")"
    emit "--- rows ---"
    scan_rows_for_page pages/admin/pricing/MerchantPricingConfig.jsx | sed 's/^/ROW /' | while IFS= read -r l; do emit "$l"; done
    keep_rows="$(scan_rows_for_page pages/admin/pricing/MerchantPricingConfig.jsx | grep -c 'tier=keep:instant' || true)"
    emit "KEEP_TIER_ROWS=${keep_rows:-0}"
    [ "${keep_n:-0}" = "1" ] || { echo "ASSERT_FAIL: KEEP_ROWS!=1" >&2; RC=1; }
    [ "${used:-0}" = "0" ] || { echo "ASSERT_FAIL: keep page consumes shared alert (false convert)" >&2; RC=1; }
    require 'KEEP_ROWS=1'
    finish R3-pricing.txt || RC=1
    ;;

  r4)
    shared="$(page_shared_uses "$PAGE_TRANSIT")"
    cf="$(code_first_check "$PAGE_TRANSIT")"
    ok="${cf##*OK=}"; ok="${ok%% *}"
    bad="${cf##*BAD=}"
    emit "PAGE=pages/admin/transit/TransitCenter.jsx"
    emit "SHARED_USES=$shared"
    emit "PERSIST_ALERT=$([ "${shared:-0}" -gt 0 ] && echo 1 || echo 0)"
    emit "CONFLICT_TEXT_SITES=$ok"
    emit "UNGUARDED_SITES=${bad:-0}"
    emit "CODE_FIRST=$([ "${bad:-0}" = "0" ] && [ "${ok:-0}" -gt 0 ] && echo 1 || echo 0)"
    # Round 9 审计失败项 2（D8）：两个冲突表单（中转网点 / 中转路由）必须「字段编辑即清空」。
    coe="$(clear_on_edit_count "$PAGE_TRANSIT")"
    emit "CLEAR_ON_EDIT_FORMS=${coe:-0}"
    emit "CLEAR_ON_EDIT=$([ "${coe:-0}" -ge 2 ] && echo 1 || echo 0)"
    emit "ERR_RESPONSE_USES=$(err_response_uses "$PAGE_TRANSIT")"
    emit "--- wiring ---"
    grep -nE "FormConflictAlert|isBusinessCorrectableConflict\(|conflictText\(|set(Site|Route)Conflict\(|onValuesChange=" "$PAGE_TRANSIT" | sed 's/^/WIRE /' | while IFS= read -r l; do emit "$l"; done
    require 'PERSIST_ALERT=1'
    require 'CODE_FIRST=1'
    require 'CLEAR_ON_EDIT=1'
    require 'ERR_RESPONSE_USES=0'
    finish R4-transit.txt || RC=1
    ;;

  r5)
    keep_n="$(scan_page_keep pages/System/MembershipLevelsPage.jsx)"
    used="$(page_shared_uses "$PAGE_MEMBER")"
    emit "PAGE=pages/System/MembershipLevelsPage.jsx"
    emit "KEEP_ROWS=${keep_n:-0}"
    emit "SHARED_USES=$used"
    emit "FALSE_CONVERT=$([ "${used:-0}" = "0" ] && echo 0 || echo 1)"
    emit "PERSIST_ALERT_UNUSED=$([ "${used:-0}" = "0" ] && echo 1 || echo 0)"
    # 门槛/金额规则在前端 Form rules（后端只有 JSON binding 40002）→ 可判定的正向证据。
    front_rule="$(grep -cE 'rules=\{\[\{[^]]*required|min_amount' "$PAGE_MEMBER" || true)"
    backend_rubric="$(grep -cE '40900|40004|40005' backend/handlers/membership_level.go 2>/dev/null || true)"
    emit "FRONTEND_RULE_SITES=${front_rule:-0}"
    emit "BACKEND_RUBRIC_CODES=${backend_rubric:-0}"
    emit "FRONTEND_ONLY_RULE=$([ "${front_rule:-0}" -gt 0 ] && [ "${backend_rubric:-0}" = "0" ] && echo 1 || echo 0)"
    emit "--- rows ---"
    scan_rows_for_page pages/System/MembershipLevelsPage.jsx | sed 's/^/ROW /' | while IFS= read -r l; do emit "$l"; done
    [ "${keep_n:-0}" = "2" ] || { echo "ASSERT_FAIL: KEEP_ROWS!=2" >&2; RC=1; }
    [ "${used:-0}" = "0" ] || { echo "ASSERT_FAIL: keep page consumes shared alert (false convert)" >&2; RC=1; }
    require 'KEEP_ROWS=2'
    require 'FRONTEND_ONLY_RULE=1'
    finish R5-membership.txt || RC=1
    ;;

  r6)
    shared="$(page_shared_uses "$PAGE_MERCHANT")"
    cf="$(code_first_check "$PAGE_MERCHANT")"
    ok="${cf##*OK=}"; ok="${ok%% *}"
    bad="${cf##*BAD=}"
    theme_ref="$(grep -c '#2459' "$PAGE_MERCHANT" || true)"
    local_whitelist="$(grep -cE '(===?|==)[[:space:]]*(40002|40004|40005|40900)\b' "$PAGE_MERCHANT" || true)"
    # 单一成功出口：handleSubmit 内 message.success 只在 `resp.code !== 20000` 守卫之后。
    success_check="$(awk '
      /const handleSubmit = async/ { infn = 1 }
      infn && /resp\.code !== 20000/ { if (!guard) guard = NR }
      infn && /message\.success\(/ { if (!succ) succ = NR; succn++ }
      infn && /^  };/ { infn = 0 }
      END { printf "guard=%d success=%d count=%d\n", guard + 0, succ + 0, succn + 0 }
    ' "$PAGE_MERCHANT")"
    guard_line="$(printf '%s' "$success_check" | sed -n 's/.*guard=\([0-9]*\).*/\1/p')"
    succ_line="$(printf '%s' "$success_check" | sed -n 's/.*success=\([0-9]*\).*/\1/p')"
    succ_count="$(printf '%s' "$success_check" | sed -n 's/.*count=\([0-9]*\).*/\1/p')"
    emit "PAGE=pages/MerchantManagement.jsx"
    emit "SHARED_USES=$shared"
    emit "PERSIST_ALERT=$([ "${shared:-0}" -gt 0 ] && echo 1 || echo 0)"
    emit "CONFLICT_TEXT_SITES=$ok"
    emit "UNGUARDED_SITES=${bad:-0}"
    emit "CODE_FIRST=$([ "${bad:-0}" = "0" ] && [ "${ok:-0}" -gt 0 ] && echo 1 || echo 0)"
    emit "THEME_2459_REF=${theme_ref:-0}"
    emit "LOCAL_CODE_WHITELIST=${local_whitelist:-0}"
    emit "THEME_2459=$([ "${theme_ref:-0}" -gt 0 ] && [ "${local_whitelist:-0}" = "0" ] && echo 1 || echo 0)"
    emit "HANDLE_SUBMIT_GUARD_LINE=${guard_line:-0}"
    emit "HANDLE_SUBMIT_SUCCESS_LINE=${succ_line:-0}"
    emit "HANDLE_SUBMIT_SUCCESS_COUNT=${succ_count:-0}"
    emit "NO_FALSE_SUCCESS=$([ "${guard_line:-0}" -gt 0 ] && [ "${succ_line:-0}" -gt "${guard_line:-0}" ] && [ "${succ_count:-0}" = "1" ] && echo 1 || echo 0)"
    # Round 9 审计失败项 1：分账配置保存（saveSettlement）同样「先判 code 再成功」，
    # 并对抛出的 ApiError 直接分类（不得再从 response.data 取载荷 → 分支死代码）。
    settle="$(fn_guard_scan "$PAGE_MERCHANT" saveSettlement)"
    s_guard="$(printf '%s' "$settle" | sed -n 's/.*guard=\([0-9]*\).*/\1/p')"
    s_succ="$(printf '%s' "$settle" | sed -n 's/.*success=\([0-9]*\).*/\1/p')"
    s_count="$(printf '%s' "$settle" | sed -n 's/.*count=\([0-9]*\).*/\1/p')"
    emit "SETTLEMENT_GUARD_LINE=${s_guard:-0}"
    emit "SETTLEMENT_SUCCESS_LINE=${s_succ:-0}"
    emit "SETTLEMENT_SUCCESS_COUNT=${s_count:-0}"
    emit "SETTLEMENT_NO_FALSE_SUCCESS=$([ "${s_guard:-0}" -gt 0 ] && [ "${s_succ:-0}" -gt "${s_guard:-0}" ] && [ "${s_count:-0}" = "1" ] && echo 1 || echo 0)"
    emit "SETTLEMENT_ERR_DIRECT=$([ "$(grep -c 'isBusinessCorrectableConflict(err)' "$PAGE_MERCHANT" || true)" -gt 0 ] && echo 1 || echo 0)"
    emit "ERR_RESPONSE_USES=$(err_response_uses "$PAGE_MERCHANT")"
    # Round 9 审计失败项 2（D8）：主表单 + 分账表单都必须「字段编辑即清空」。
    coe="$(clear_on_edit_count "$PAGE_MERCHANT")"
    emit "CLEAR_ON_EDIT_FORMS=${coe:-0}"
    emit "CLEAR_ON_EDIT=$([ "${coe:-0}" -ge 2 ] && echo 1 || echo 0)"
    # Rev.9 R6：列表视图删除（无输入可改）→ 先判 code 再成功 + 失败用 30 秒 toast。
    del="$(fn_guard_scan "$PAGE_MERCHANT" handleDelete)"
    d_guard="$(printf '%s' "$del" | sed -n 's/.*guard=\([0-9]*\).*/\1/p')"
    d_succ="$(printf '%s' "$del" | sed -n 's/.*success=\([0-9]*\).*/\1/p')"
    d_count="$(printf '%s' "$del" | sed -n 's/.*count=\([0-9]*\).*/\1/p')"
    del_block="$(awk '/const handleDelete = async/ { infn = 1 } infn { print } infn && /^  };$/ { infn = 0 }' "$PAGE_MERCHANT")"
    d_errs="$(printf '%s\n' "$del_block" | grep -c 'message\.error(' || true)"
    d_toast="$(printf '%s\n' "$del_block" | grep -c 'LIST_TOAST_SECONDS' || true)"
    d_const="$(grep -c '^const LIST_TOAST_SECONDS = 30;' "$PAGE_MERCHANT" || true)"
    emit "DELETE_GUARD_LINE=${d_guard:-0}"
    emit "DELETE_SUCCESS_LINE=${d_succ:-0}"
    emit "DELETE_SUCCESS_COUNT=${d_count:-0}"
    emit "DELETE_ERR_SITES=${d_errs:-0}"
    emit "DELETE_TOAST_SITES=${d_toast:-0}"
    emit "DELETE_NO_FALSE_SUCCESS=$([ "${d_guard:-0}" -gt 0 ] && [ "${d_succ:-0}" -gt "${d_guard:-0}" ] && [ "${d_count:-0}" = "1" ] && echo 1 || echo 0)"
    emit "LIST_TOAST_SECONDS=$([ "${d_const:-0}" = "1" ] && [ "${d_errs:-0}" -ge 1 ] && [ "${d_toast:-0}" -ge "${d_errs:-0}" ] && echo 30 || echo 0)"
    # Rev.9 R6 页面级不变量：本单 5 文件每条 `await api.* → message.success` 路径都必须有 code 守卫。
    emit "--- success paths ---"
    success_paths=0
    unguarded_paths=0
    while IFS=$'\t' read -r rel fn g s guarded; do
      [ -n "${rel:-}" ] || continue
      emit "PATH ${rel}:${fn} guard_line=${g} success_line=${s}"
      success_paths=$((success_paths + 1))
      [ "${guarded:-0}" = "1" ] || unguarded_paths=$((unguarded_paths + 1))
    done < <(success_path_rows "${BATCH_RELS[@]}")
    emit "SUCCESS_PATHS=${success_paths}"
    emit "UNGUARDED_SUCCESS_PATHS=${unguarded_paths}"
    # 改名 409 语义由后端 #2459 决定（本单不自写白名单）→ 显式标注延后项。
    emit "DEFER_2459=$([ "${theme_ref:-0}" -gt 0 ] && [ "${local_whitelist:-0}" = "0" ] && echo 1 || echo 0)"
    emit "--- wiring ---"
    grep -nE "FormConflictAlert|isBusinessCorrectableConflict\(|conflictText\(|resp\.code !== 20000|onValuesChange=|#2459|LIST_TOAST_SECONDS" "$PAGE_MERCHANT" | sed 's/^/WIRE /' | while IFS= read -r l; do emit "$l"; done
    require 'PERSIST_ALERT=1'
    require 'THEME_2459=1'
    require 'CODE_FIRST=1'
    require 'NO_FALSE_SUCCESS=1'
    require 'DEFER_2459=1'
    require 'SETTLEMENT_NO_FALSE_SUCCESS=1'
    require 'SETTLEMENT_ERR_DIRECT=1'
    require 'ERR_RESPONSE_USES=0'
    require 'CLEAR_ON_EDIT=1'
    require 'DELETE_NO_FALSE_SUCCESS=1'
    require 'LIST_TOAST_SECONDS=30'
    require 'UNGUARDED_SUCCESS_PATHS=0'
    [ "${success_paths:-0}" -gt 0 ] || { echo "ASSERT_FAIL: SUCCESS_PATHS=0 (scanner blind)" >&2; RC=1; }
    [ "${unguarded_paths:-0}" = "0" ] || { echo "ASSERT_FAIL: UNGUARDED_SUCCESS_PATHS!=0" >&2; RC=1; }
    [ "${d_guard:-0}" -gt 0 ] && [ "${d_succ:-0}" -gt "${d_guard:-0}" ] || { echo "ASSERT_FAIL: DELETE_GUARD_LINE !< DELETE_SUCCESS_LINE" >&2; RC=1; }
    finish R6-merchant.txt || RC=1
    ;;

  r8)
    reuse=0; keep_no_alert=0; alert_dup=0; code_list=0
    for f in "${BATCH_PAGES[@]}"; do
      u="$(page_shared_uses "$f")"
      [ "${u:-0}" -gt 0 ] && reuse=$((reuse + 1))
      alert_dup=$((alert_dup + $(page_alerts "$f")))
      code_list=$((code_list + $(page_code_lists "$f")))
      emit "PAGE=$f shared_uses=${u:-0}"
    done
    for f in "${KEEP_PAGES[@]}"; do
      u="$(page_shared_uses "$f")"
      [ "${u:-0}" = "0" ] && keep_no_alert=$((keep_no_alert + 1))
    done
    residual="$(scan_metric RESIDUAL_ROWS)"
    unclassified="$(scan_metric UNCLASSIFIED)"
    emit "SHARED_REUSE=$reuse"
    emit "KEEP_PAGES_NO_ALERT=$keep_no_alert"
    emit "LOCAL_ALERT_DUP=$alert_dup"
    emit "LOCAL_CODE_LIST=$code_list"
    emit "BUSINESS_TOAST_RESIDUAL=${residual:-0}"
    emit "UNCLASSIFIED=${unclassified:-0}"
    emit "SHARED_OWNER=frontend-pc/src/components/FormConflictAlert.jsx + frontend-pc/src/utils/formConflict.js"
    [ "$reuse" = "2" ] || { echo "ASSERT_FAIL: SHARED_REUSE!=2" >&2; RC=1; }
    [ "$keep_no_alert" = "3" ] || { echo "ASSERT_FAIL: KEEP_PAGES_NO_ALERT!=3" >&2; RC=1; }
    [ "${residual:-0}" = "0" ] || { echo "ASSERT_FAIL: BUSINESS_TOAST_RESIDUAL!=0" >&2; RC=1; }
    require 'SHARED_REUSE=2'
    require 'KEEP_PAGES_NO_ALERT=3'
    require 'BUSINESS_TOAST_RESIDUAL=0'
    finish R8-residual.txt || RC=1
    ;;

  r9)
    BUILD_LOG="$REPO/tmp/verify-2489-r9-build.log"
    if [ -x "$HEAVY_RUN" ]; then
      ( cd frontend-pc && "$HEAVY_RUN" -- npm run build ) > "$BUILD_LOG" 2>&1
    else
      ( cd frontend-pc && npm run build ) > "$BUILD_LOG" 2>&1
    fi
    BUILD_EXIT=$?
    emit "BUILD_CMD=cd frontend-pc && npm run build"
    emit "PC_BUILD=$BUILD_EXIT"
    tail -3 "$BUILD_LOG" | sed 's/^/BUILD_TAIL: /' | while IFS= read -r l; do emit "$l"; done

    LINT_LOG="$REPO/tmp/verify-2489-r9-lint.log"
    LINT_FILES=(
      "src/pages/MerchantManagement.jsx"
      "src/pages/admin/transit/TransitCenter.jsx"
    )
    if [ -x "$HEAVY_RUN" ]; then
      ( cd frontend-pc && "$HEAVY_RUN" -- npx eslint "${LINT_FILES[@]}" ) > "$LINT_LOG" 2>&1
    else
      ( cd frontend-pc && npx eslint "${LINT_FILES[@]}" ) > "$LINT_LOG" 2>&1
    fi
    LINT_EXIT=$?
    emit "LINT_CMD=cd frontend-pc && npx eslint ${LINT_FILES[*]}"
    emit "LINT_EXIT=$LINT_EXIT"
    tail -5 "$LINT_LOG" | sed 's/^/LINT_TAIL: /' | while IFS= read -r l; do emit "$l"; done
    [ "$BUILD_EXIT" = "0" ] || { echo "ASSERT_FAIL: build failed" >&2; RC=1; }
    [ "$LINT_EXIT" = "0" ] || { echo "ASSERT_FAIL: eslint failed" >&2; RC=1; }
    require 'PC_BUILD=0'
    require 'LINT_EXIT=0'
    finish R9-build-lint.txt || RC=1
    ;;

  r10)
    REPORT="$OUT_DIR/pre-ready-$ISSUE.json"
    PLAN_FILE="$OUT_DIR/plan.md"
    PLAN_SHA="$(sha256sum "$PLAN_FILE" 2>/dev/null | awk '{print $1}')"
    emit "PLAN_FILE=docs/evidence/$ISSUE/plan.md"
    emit "PLAN_SHA256=${PLAN_SHA:-missing}"
    emit "GATE_REPORT=docs/evidence/$ISSUE/pre-ready-$ISSUE.json"
    if [ -f "$REPORT" ]; then
      GATE_OVERALL="$(jq -r '.overall // empty' "$REPORT" 2>/dev/null)"
      GATE_PLAN_SHA="$(jq -r '.plan_sha256 // empty' "$REPORT" 2>/dev/null)"
      GATE_P5="$(jq -r '(.checks // [])[] | select(.id == "P5") | .status' "$REPORT" 2>/dev/null | head -1)"
      emit "GATE_OVERALL=${GATE_OVERALL:-missing}"
      emit "GATE_PLAN_SHA256=${GATE_PLAN_SHA:-missing}"
      emit "GATE_P5=${GATE_P5:-missing} (D6: sub-task full gate belongs to parent #2486)"
      if [ "$GATE_OVERALL" = "PASS" ] && [ "$GATE_PLAN_SHA" = "$PLAN_SHA" ]; then
        emit "GATE_RESULT=PASS"
      else
        emit "GATE_RESULT=FAIL"
        echo "ASSERT_FAIL: gate report is not PASS for the current plan (overall=${GATE_OVERALL:-missing})" >&2
        RC=1
      fi
    else
      emit "GATE_OVERALL=missing"
      emit "GATE_RESULT=FAIL"
      echo "ASSERT_FAIL: gate report missing: $REPORT" >&2
      RC=1
    fi

    PLAN_SOURCE_OUT="$(bash "$HOME/.config/opencode/scripts/plan-source.sh" --issue "$ISSUE" 2>&1)"
    emit "--- plan-source ---"
    printf '%s\n' "$PLAN_SOURCE_OUT" | sed 's/^/PLAN_SOURCE_LINE: /' | while IFS= read -r l; do emit "$l"; done
    if printf '%s\n' "$PLAN_SOURCE_OUT" | grep -q '^PLAN_SOURCE: PASS'; then
      emit "PLAN_SOURCE=PASS"
    else
      emit "PLAN_SOURCE=FAIL"
      echo "ASSERT_FAIL: plan-source did not report PASS" >&2
      RC=1
    fi

    DRIFT="$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ':(exclude)tmp')"
    emit "TREE_CLEAN=$([ -z "$DRIFT" ] && echo 1 || echo 0)"
    [ -z "$DRIFT" ] || { echo "ASSERT_FAIL: working tree not clean for direct full gate" >&2; RC=1; }

    FULL_LOG="$REPO/tmp/verify-2489-r10-build.log"
    if [ -x "$HEAVY_RUN" ]; then
      ( cd frontend-pc && "$HEAVY_RUN" -- npm run build ) > "$FULL_LOG" 2>&1
    else
      ( cd frontend-pc && npm run build ) > "$FULL_LOG" 2>&1
    fi
    FULL_EXIT=$?
    emit "FULL_GATE_CMD=cd frontend-pc && npm run build"
    emit "FULL_GATE_DIRECT_EXIT=$FULL_EXIT"
    tail -3 "$FULL_LOG" | sed 's/^/FULL_GATE_TAIL: /' | while IFS= read -r l; do emit "$l"; done
    [ "$FULL_EXIT" = "0" ] || { echo "ASSERT_FAIL: full PC build failed" >&2; RC=1; }
    require 'GATE_RESULT=PASS'
    require 'PLAN_SOURCE=PASS'
    require 'FULL_GATE_DIRECT_EXIT=0'
    finish R10-gate.txt || RC=1
    ;;

  r11)
    NODE_BIN="${NODE_BIN:-node}"
    TEST_FILE="$REPO/tmp/verify-2489-r11.mjs"
    cat > "$TEST_FILE" <<'EOF'
import { resolveHttpFailure } from '../frontend-pc/src/services/apiError.js'

const out = []
out.push(`API_ERROR_CODE=${(() => {
  const r = resolveHttpFailure(400, { code: 40002, message: '信息不完整，请补充必填项' })
  return r.kind === 'throw' && r.value.name === 'ApiError' && r.value.code === 40002 && r.value.status === 400 ? 1 : 0
})()}`)

// 409：必须返回对象且 code 非 20000（否则页面会落到 message.success = 假成功）
const r409 = resolveHttpFailure(409, { code: 40900, message: '商户名称已存在' })
out.push(`NO_SUCCESS_ON_409=${r409.kind === 'result' && r409.value.code !== 20000 && r409.value.code === 40900 ? 1 : 0}`)
out.push(`CONFLICT_TEXT_409=${r409.value.message}`)

// 404：同样返回对象且 code=40400 ≠ 20000 → 页面必须判 code，不得显示「保存成功」
//（Round 9 审计失败项 1：分账配置 404 merchant not found 曾直接落到成功提示）
const r404 = resolveHttpFailure(404, { message: 'merchant not found' })
out.push(`NO_SUCCESS_ON_404=${r404.kind === 'result' && r404.value.code === 40400 && r404.value.code !== 20000 ? 1 : 0}`)

// 500：抛错且不带 code → 页面只能走 toast（瞬时提示）
const r500 = resolveHttpFailure(500, { message: 'internal error' })
out.push(`TOAST_ON_500=${r500.kind === 'throw' && r500.value.code === undefined ? 1 : 0}`)

// 损坏 payload 不得抛解析异常
const broken = resolveHttpFailure(400, 'not-an-object')
out.push(`BROKEN_PAYLOAD_SAFE=${broken.kind === 'throw' ? 1 : 0}`)

// 网络失败：fetch reject 不会进入 resolveHttpFailure（无响应）→ 页面 catch 走 toast
out.push('NETWORK_PATH=throw-without-response')
console.log(out.join('\n'))
EOF
    ( cd "$REPO/tmp" && "$NODE_BIN" "$TEST_FILE" ) > "$REPO/tmp/verify-2489-r11.out" 2>&1
    NODE_EXIT=$?
    emit "TRANSPORT_UNDER_TEST=frontend-pc/src/services/apiError.js::resolveHttpFailure (consumed by api.js)"
    emit "NODE_EXIT=$NODE_EXIT"
    while IFS= read -r l; do emit "$l"; done < "$REPO/tmp/verify-2489-r11.out"
    [ "$NODE_EXIT" = "0" ] || { echo "ASSERT_FAIL: node transport test failed" >&2; RC=1; }
    require 'API_ERROR_CODE=1'
    require 'NO_SUCCESS_ON_409=1'
    require 'NO_SUCCESS_ON_404=1'
    require 'TOAST_ON_500=1'
    finish R11-transport.txt || RC=1
    ;;
esac

exit "$RC"
