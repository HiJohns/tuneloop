#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3405.sh — evidence runner for #3405
#   H5 维修服务单（`type=repair_service`）支付成功后回维修单详情，与 weapp #2115
#   等价；不落通用 `/success`（租赁口径文案 + 仅「返回首页」）。
#
# 用法：bash scripts/verify-3405.sh <r1|r2|r3|r4|r5> [<row> ...]
#   r1  docs/evidence/3405/R1-repair-success-landing.txt
#       jsdom 真实渲染（`@testing-library/react` `render(` + `fireEvent.click` +
#       `useLocation`）：repair_service 落 `/repair-service-detail?order_id=…`、
#       不落 `/success`、damage 仍落 `/success`、修前形态负例可判假。
#   r2  docs/evidence/3405/R2-docs.txt
#       两份文档新增口径的 `grep -c` 计数（RS-03 落点行 / §2.1 对齐行 / 目标路径引用）。
#   r3  docs/evidence/3405/R3-eslint.txt
#       改动源文件 ESLint 退出码与 `no-undef` 命中数。
#   r4  docs/evidence/3405/R4-smoke.txt
#       全量 `npm run smoke`（含本单新增用例）退出码 + 通过文件数/失败标记。
#   r5  docs/evidence/3405/R5-h5-build.txt
#       `npm run build`（Vite H5 生产构建，Node 22）退出码 + 产物 bundle 存在。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：生成证据时按 r1→r5 顺序跑完，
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
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3405.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3405.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3405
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
  _node_ver="$(node --version 2>/dev/null || true)"
  case "$_node_ver" in
    v22.*) NODE22_BIN="$(dirname "$(command -v node)")" ;;
  esac
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="dcff2372aae83099d6a6f59f7f3a53f11b511ef6"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

FM="frontend-mobile"
PAYMENT="$FM/src/pages/Payment.jsx"
TEST_FILE="scripts/page-smoke/payment-repair-success-3405.test.jsx"
DOC_RS="docs/cases/repair-service.md"
DOC_PARITY="docs/cases/h5-weapp-differences.md"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r1.log" rc
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t "^R1 " ) >"$log" 2>&1
  rc=$?
  # 逐行回放 vitest 输出（用例自身 emit 的 token 也在这里）。
  cat "$log"
  verify_lib_emit "P3405_R1_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local rs03 hit1=0 hit2=0 hit3=0
  [ -f "$DOC_RS" ] || { echo "ERROR: missing $DOC_RS" >&2; return 1; }
  [ -f "$DOC_PARITY" ] || { echo "ERROR: missing $DOC_PARITY" >&2; return 1; }

  # RS-03 段：`#3405` 与 `/repair-service-detail?order_id=` 必须同现于新增落点行。
  rs03="$(awk '/^## RS-03/{f=1} /^## RS-04/{f=0} f' "$DOC_RS")"
  printf '%s\n' "$rs03" | grep -qE '#3405.*/repair-service-detail\?order_id=' && hit1=1

  # `h5-weapp-differences.md` §2.1：新增对齐行（`#3405`）与目标页引用。
  local parity
  parity="$(awk '/^### 2\.1/{f=1;next} /^## /{f=0} f' "$DOC_PARITY")"
  printf '%s\n' "$parity" | grep -q '#3405' && hit2=1
  printf '%s\n' "$parity" | grep -E '#3405' | grep -q 'repair-service-detail' && hit3=1

  echo "--- RS-03 landing line ---"
  printf '%s\n' "$rs03" | grep '#3405' || true
  echo "--- §2.1 parity row ---"
  printf '%s\n' "$parity" | grep '#3405' || true

  verify_lib_emit "P3405_DOC_RS03_LANDING=$hit1"
  verify_lib_emit "P3405_DOC_PARITY_ROW=$hit2"
  verify_lib_emit "P3405_DOC_TARGET_REF=$hit3"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r3.log" rc no_undef files=0
  for f in "src/pages/Payment.jsx" "$TEST_FILE"; do
    [ -f "$FM/$f" ] && files=$((files + 1))
  done
  ( cd "$FM" && heavy npx eslint src/pages/Payment.jsx "$TEST_FILE" ) >"$log" 2>&1
  rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$log" || true
  no_undef="$(grep -c 'no-undef' "$log" || true)"
  [ -n "$no_undef" ] || no_undef=0
  verify_lib_emit "P3405_ESLINT_EXIT=$rc"
  verify_lib_emit "P3405_ESLINT_NO_UNDEF=$no_undef"
  verify_lib_emit "P3405_ESLINT_FILES=$files"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r4.log" rc passed_files failed_tokens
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
  verify_lib_emit "P3405_SMOKE_EXIT=$rc"
  verify_lib_emit "P3405_SMOKE_PASSED_FILES_POSITIVE=$passed_files"
  verify_lib_emit "P3405_SMOKE_FAILED_TOKENS=$failed_tokens"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r5.log" rc bundle=0
  ( cd "$FM" && heavy npm run build ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build (tail) ---"
  tail -n 20 "$log" || true
  # Vite 产物：dist/assets/index-<hash>.js
  if ls "$FM"/dist/assets/index-*.js >/dev/null 2>&1; then
    bundle=1
    echo "PROBE: $(ls "$FM"/dist/assets/index-*.js | head -1) present"
  else
    echo "PROBE: dist/assets/index-*.js MISSING"
  fi
  verify_lib_emit "P3405_H5_BUILD_EXIT=$rc"
  verify_lib_emit "P3405_H5_BUILD_BUNDLE=$bundle"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-repair-success-landing.txt" ;;
    r2) artifact="$OUT_DIR/R2-docs.txt" ;;
    r3) artifact="$OUT_DIR/R3-eslint.txt" ;;
    r4) artifact="$OUT_DIR/R4-smoke.txt" ;;
    r5) artifact="$OUT_DIR/R5-h5-build.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  # 合同命令不含重定向（计划冻结）：runner 自身 tee 到仓库可见产物，
  # 保证 `bash scripts/verify-3405.sh r<N>` 单条命令即可产出可对账 artifact。
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
