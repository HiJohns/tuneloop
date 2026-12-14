#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3399.sh — evidence runner for #3399
#   H5「维修服务单补缴」跳转键 `order_id` → `id`，以及 H5 支付页
#   `repair_service` 补缴明细（items + 「合计」）渲染。
#
# 用法：bash scripts/verify-3399.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1  docs/evidence/3399/R1-nav-param.txt
#       jsdom 真实渲染（`@testing-library/react` `render(` + `fireEvent.click` +
#       `MemoryRouter`/`useLocation` 探针）：点击「去补缴」后目标 URL 的
#       `type`/`id` 键；租赁补缴对照；修前形态负例（`order_id=`）可判红。
#   r2  docs/evidence/3399/R2-detail-render.txt
#       `/payment?type=repair_service&id=<uuid>` 渲染明细行 + 「合计」+ 支付按钮，
#       `/pay/calculate` 请求体 `id` 为 uuid；修前形态负例（无 `repair_service` 分支）。
#   r3  docs/evidence/3399/R3-legacy-shape.txt
#       旧形态 `order_id=` 直达不可支付（无明细/无支付按钮/落终止文案）+ 空 id 请求。
#   r4  docs/evidence/3399/R4-eslint.txt
#       两个改动源文件 ESLint 退出码与 `no-undef` 命中数。
#   r5  docs/evidence/3399/R5-h5-build.txt
#       `npm run build`（Vite H5 生产构建，Node 22）退出码。
#   r6  docs/evidence/3399/R6-smoke.txt
#       全量 `npm run smoke`（含本单新增用例）退出码 + 通过文件数/失败标记。
#   r7  docs/evidence/3399/R7-weapp-probe.txt
#       `npm run build:weapp` 退出码 + wxml 原生 HTML 标签探针 + 两页产物存在。
#   r8  docs/evidence/3399/R8-docs.txt
#       文档口径 `grep` 计数（旧陈述零命中 / 新口径命中 / 差异清单登记行）。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：生成证据时按 r1→r8 顺序跑完，
#     再按同一顺序跑一遍即可全绿。
#   * 重命令（vitest / npm build / eslint）经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
#     Taro v4 必须 Node 22（Node 24 → `module is not defined in ES module scope`）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3399.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3399.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3399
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

# Taro v4 只支持 Node 22（Node 24 → `module is not defined in ES module scope`）。
NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
fi
if [ -z "$NODE22_BIN" ]; then
  # 回退：PATH 上的 node 已是 v22 时直接使用（node 由 nvm/system 提供，路径不固定）。
  if node -v 2>/dev/null | grep -qE '^v22\.'; then
    NODE22_BIN="$(dirname "$(command -v node)")"
  fi
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="1918e9f5999736f7ec250b39a8a41d336b853d2a"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

FM="frontend-mobile"
MESSAGE_DETAIL="$FM/src/pages/MessageDetail.jsx"
PAYMENT="$FM/src/pages/Payment.jsx"
TEST_FILE="scripts/page-smoke/shortfall-payment-param-3399.test.jsx"
DOC_REPAIR="docs/cases/repair-service.md"
DOC_PARITY="docs/cases/h5-weapp-differences.md"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# 单行渲染证据：单文件 + 用例名过滤（`-t '^R<N> '`）。
row_render() { # <row-id> <PREFIX> <EXIT_TOKEN>
  local row="$1" prefix="$2" exit_token="$3" log rc
  verify_lib_provenance "$ISSUE" || return 2
  log="$WORK/${row}.log"
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t "^${prefix} " ) >"$log" 2>&1
  rc=$?
  # 逐行回放 vitest 输出（用例自身 emit 的 token 也在这里）。
  cat "$log"
  verify_lib_emit "${exit_token}=$rc"
  verify_lib_finish "$ISSUE"
}

row_r1() { row_render r1 R1 P3399_R1_EXIT; }
row_r2() { row_render r2 R2 P3399_R2_EXIT; }
row_r3() { row_render r3 R3 P3399_R3_EXIT; }

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r4.log" rc no_undef files
  files=0
  for f in "$MESSAGE_DETAIL" "$PAYMENT"; do [ -f "$f" ] && files=$((files + 1)); done
  ( cd "$FM" && heavy npx eslint src/pages/MessageDetail.jsx src/pages/Payment.jsx ) >"$log" 2>&1
  rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$log" || true
  no_undef="$(grep -c 'no-undef' "$log" || true)"
  [ -n "$no_undef" ] || no_undef=0
  verify_lib_emit "P3399_ESLINT_EXIT=$rc"
  verify_lib_emit "P3399_ESLINT_NO_UNDEF=$no_undef"
  verify_lib_emit "P3399_ESLINT_FILES=$files"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r5.log" rc
  ( cd "$FM" && heavy npm run build ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build (tail) ---"
  tail -n 20 "$log" || true
  verify_lib_emit "P3399_H5_BUILD_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r6.log" rc passed_files failed_tokens
  ( cd "$FM" && heavy npm run smoke ) >"$log" 2>&1
  rc=$?
  echo "--- npm run smoke (tail) ---"
  tail -n 30 "$log" || true
  # vitest 汇总行：` Test Files  63 passed (63)` / `... 1 failed | 62 passed (63)`
  passed_files="$(grep -oE 'Test Files[[:space:]]+.*' "$log" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed_files" ] || passed_files=0
  if [ "$passed_files" -gt 0 ]; then passed_files=1; else passed_files=0; fi
  failed_tokens="$(grep -cE '^[[:space:]]*Test Files[[:space:]]+.*[0-9]+ failed' "$log" || true)"
  [ -n "$failed_tokens" ] || failed_tokens=0
  verify_lib_emit "P3399_SMOKE_EXIT=$rc"
  verify_lib_emit "P3399_SMOKE_PASSED_FILES_POSITIVE=$passed_files"
  verify_lib_emit "P3399_SMOKE_FAILED_TOKENS=$failed_tokens"
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r7.log" rc native_tags pages=0
  ( cd "$FM" && heavy npm run build:weapp ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build:weapp (tail) ---"
  tail -n 20 "$log" || true

  native_tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  native_tags="${native_tags:-0}"

  for page in message-detail payment; do
    if [ -f "$FM/dist-weapp/pages-weapp/$page/index.js" ]; then
      pages=$((pages + 1))
      echo "PROBE: dist-weapp/pages-weapp/$page/index.js present"
    else
      echo "PROBE: dist-weapp/pages-weapp/$page/index.js MISSING"
    fi
  done

  echo "--- wxml native-tag probe ---"
  if [ "$native_tags" = "0" ]; then
    echo "PROBE: no native HTML tags in dist-weapp/*.wxml (base.wxml excluded)"
  else
    { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' || true
  fi

  verify_lib_emit "P3399_WEAPP_BUILD_EXIT=$rc"
  verify_lib_emit "P3399_WEAPP_NATIVE_TAGS=$native_tags"
  verify_lib_emit "P3399_WEAPP_PAGE_BUNDLE=$pages"
  verify_lib_finish "$ISSUE"
}

row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  local old_hits new_hits parity_rows
  # 旧陈述（历史基线，已被纠正）应为 0 命中。
  old_hits="$(grep -cF '统一使用 `order_id`' "$DOC_REPAIR" || true)"
  [ -n "$old_hits" ] || old_hits=0
  # 新口径（target semantics）：`id=<维修单id>`。
  new_hits="$(grep -cF '`id=<维修单id>`' "$DOC_REPAIR" || true)"
  [ -n "$new_hits" ] || new_hits=0
  # 差异清单 §2.1 的登记行（每行都带 `#3399` 来源号）。
  parity_rows="$(grep -cF '#3399' "$DOC_PARITY" || true)"
  [ -n "$parity_rows" ] || parity_rows=0

  echo "--- docs口径核对 ---"
  echo "OLD_CLAIM('统一使用 \`order_id\`') hits=$old_hits in $DOC_REPAIR"
  echo "NEW_CLAIM('\`id=<维修单id>\`') hits=$new_hits in $DOC_REPAIR"
  echo "PARITY_ROWS('#3399') hits=$parity_rows in $DOC_PARITY"
  grep -nF '`id=<维修单id>`' "$DOC_REPAIR" || true
  grep -nF '#3399' "$DOC_PARITY" || true

  verify_lib_emit "P3399_DOC_OLD_CLAIM_HITS=$old_hits"
  verify_lib_emit "P3399_DOC_NEW_CLAIM=$new_hits"
  verify_lib_emit "P3399_DOC_PARITY_ROWS=$parity_rows"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-nav-param.txt" ;;
    r2) artifact="$OUT_DIR/R2-detail-render.txt" ;;
    r3) artifact="$OUT_DIR/R3-legacy-shape.txt" ;;
    r4) artifact="$OUT_DIR/R4-eslint.txt" ;;
    r5) artifact="$OUT_DIR/R5-h5-build.txt" ;;
    r6) artifact="$OUT_DIR/R6-smoke.txt" ;;
    r7) artifact="$OUT_DIR/R7-weapp-probe.txt" ;;
    r8) artifact="$OUT_DIR/R8-docs.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  # 合同命令不含重定向（计划冻结）：runner 自身 tee 到仓库可见产物，
  # 保证 `bash scripts/verify-3399.sh r<N>` 单条命令即可产出可对账 artifact。
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
      r6) row_r6 ;;
      r7) row_r7 ;;
      r8) row_r8 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
