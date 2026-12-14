#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3261.sh — evidence runner for #3261
#   PC 网点表单/详情经营模式收敛：合作店移除、加盟店暂关、类型中文标签
#
# 用法：bash scripts/verify-3261.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3261/R1-site-type-util.txt
#       frontend-pc/tests/siteType-3261.test.mjs 纯函数真值表（标签 6 类输入 /
#       选项集合与 disabled / 创建归一化 / payload 键集合）+ 两条朴素实现负例。
#   r2  docs/evidence/3261/R2-page-wiring.txt
#       frontend-pc/tests/siteTypeWiring-3261.test.mjs 页面接线守卫（详情 Tag/
#       Descriptions、表单 options 来源、编辑只读、payload 单点、中转中心复用）
#       + 两条源码变异负例（回填裸渲染 / 回填内联 payload）。
#   r3  docs/evidence/3261/R3-bulk-import-hint.txt
#       批量导入提示文案 token + frontend-pc/src 全库「合作店」计数 + 合成前像负例。
#   r4  docs/evidence/3261/R4-pc-lint-build.txt
#       ESLint（4 个改动文件）`no-undef` 计数与退出码 + `npm run build` 退出码。
#   r5  docs/evidence/3261/R5-ui-doc.txt
#       ui.md §3.10.2.1「当前阶段 / 解锁条件」token + 可选合作店残留 + 合成前像负例。
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance 3261`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact；其余行未落盘时对账必然 FAIL，属预期。
#   * 重命令（node --test / npx eslint / npm run build）经 heavy-run.sh
#     （host 锁只覆盖单条命令）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3261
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

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="192f57204361a32b7c1684f2076fa9cec41b4774"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# node_test_tokens <prefix> <test-file> <log>
#   runs `node --test`, then emits the contract token lines the test printed.
node_test_tokens() {
  local prefix="$1" test_file="$2" log="$3" rc
  heavy node --test "$test_file" >"$log" 2>&1
  rc=$?
  echo "node-test[$test_file] exit=$rc (log: $log)" >&2
  grep -oE "${prefix}_[A-Z0-9_]+=(-|[0-9]+)" "$log" | sort -u
  verify_lib_emit "${prefix}_NODE_TEST_EXIT=$rc"
}

case "$MODE" in
  r1)
    OUT="$OUT_DIR/R1-site-type-util.txt"
    {
      verify_lib_provenance "$ISSUE"
      node_test_tokens R1 frontend-pc/tests/siteType-3261.test.mjs tmp/r1-node-test.log
      verify_lib_finish "$ISSUE"
    } >"$OUT"
    rc=$?
    ;;

  r2)
    OUT="$OUT_DIR/R2-page-wiring.txt"
    {
      verify_lib_provenance "$ISSUE"
      node_test_tokens R2 frontend-pc/tests/siteTypeWiring-3261.test.mjs tmp/r2-node-test.log
      verify_lib_finish "$ISSUE"
    } >"$OUT"
    rc=$?
    ;;

  r3)
    OUT="$OUT_DIR/R3-bulk-import-hint.txt"
    HINT_FILE="frontend-pc/src/pages/SiteBulkImport.jsx"

    # 合成前像（修改前文案），用于证明「同一判定能判红」。
    PREFIX_HINT='type 可选：直营店 / 加盟店 / 合作店'
    CURRENT_HINT="$(grep -F 'description="parent_name 为 - 表示顶级网点' "$HINT_FILE" | head -1)"

    hint_direct() { printf '%s' "$1" | grep -qF '直营店（direct）'; }
    hint_closed() { printf '%s' "$1" | grep -qF '加盟店暂不支持'; }
    hint_no_coop() { ! printf '%s' "$1" | grep -qF '合作店'; }
    hint_ok() { hint_direct "$1" && hint_closed "$1" && hint_no_coop "$1"; }

    COOP_HITS="$(grep -r -o "合作店" frontend-pc/src 2>/dev/null | wc -l | tr -d ' ')"

    {
      verify_lib_provenance "$ISSUE"
      echo "# hint: $CURRENT_HINT"
      hint_direct "$CURRENT_HINT" && verify_lib_emit "R3_HINT_DIRECT=1" || verify_lib_emit "R3_HINT_DIRECT=0"
      hint_closed "$CURRENT_HINT" && verify_lib_emit "R3_HINT_FRANCHISE_CLOSED=1" || verify_lib_emit "R3_HINT_FRANCHISE_CLOSED=0"
      verify_lib_emit "R3_COOP_HITS_SRC=$COOP_HITS"
      echo "# negative pre-image: $PREFIX_HINT"
      hint_ok "$PREFIX_HINT" && verify_lib_emit "R3_NEG_PREFIX_COOP_RED=0" || verify_lib_emit "R3_NEG_PREFIX_COOP_RED=1"
      verify_lib_finish "$ISSUE"
    } >"$OUT"
    rc=$?
    ;;

  r4)
    OUT="$OUT_DIR/R4-pc-lint-build.txt"
    ESLINT_LOG="tmp/r4-eslint.log"
    BUILD_LOG="tmp/r4-build.log"

    ( cd frontend-pc && heavy npx eslint \
        src/utils/siteType.js \
        src/pages/SiteManagement.jsx \
        src/pages/SiteBulkImport.jsx \
        src/pages/admin/transit/TransitCenter.jsx ) >"$ESLINT_LOG" 2>&1
    ESLINT_RC=$?
    NO_UNDEF="$(grep -c "no-undef" "$ESLINT_LOG" 2>/dev/null || true)"
    NO_UNDEF="${NO_UNDEF:-0}"

    ( cd frontend-pc && heavy npm run build >"../$BUILD_LOG" 2>&1 )
    BUILD_RC=$?

    {
      verify_lib_provenance "$ISSUE"
      echo "# eslint log: $ESLINT_LOG (exit=$ESLINT_RC)"
      echo "# build log: $BUILD_LOG (exit=$BUILD_RC)"
      verify_lib_emit "R4_ESLINT_NO_UNDEF=$NO_UNDEF"
      verify_lib_emit "R4_ESLINT_EXIT=$ESLINT_RC"
      verify_lib_emit "R4_PC_BUILD_EXIT=$BUILD_RC"
      verify_lib_finish "$ISSUE"
    } >"$OUT"
    rc=$?
    ;;

  r5)
    OUT="$OUT_DIR/R5-ui-doc.txt"
    DOC="docs/spec/ui/ui.md"
    SECTION="$(awk '/^#### 3\.10\.2\.1/{f=1} f{print} /^### 3\.10\.3/{exit}' "$DOC")"

    # 合成前像：修改前的两种表单表现（加盟店「所有人必填」、合作店「不提供」）。
    PREFIX_SECTION="$(cat <<'EOF'
| 类型 | 表单表现 | IAM 组织 |
|---|---|---|
| 直营店（默认） | 管理员**可选**（允许零成员） | `parent_id = 商户 org_id`（branch，无 OWNER） |
| 加盟店 | **所有人（OWNER）必填** + 管理员可选 | 命名空间下独立组织（franchise，有 OWNER）+ `org_link` 关联当前商户 |
| 合作店 | **不提供**（暂不做） | — |
EOF
)"

    stage_line() { printf '%s' "$1" | grep -qF '当前阶段'; }
    unlock_ref() { printf '%s' "$1" | grep -qF 'beaconiam#509'; }
    franchise_closed() { printf '%s' "$1" | grep -qF '暂未开放'; }
    # 「合作店」被写成可选/提供（排除「不提供」这一目标态写法）的子句数。
    # 先按中文标点与表格竖线切子句，避免同一行里的「直营店可选」污染判定。
    stale_selectable_coop() {
      printf '%s\n' "$1" \
        | sed 's/[；;。，,|]/\n/g' \
        | grep -F '合作店' \
        | sed 's/不提供//g' \
        | grep -E '可选|提供' \
        | wc -l | tr -d ' '
    }

    STALE="$(stale_selectable_coop "$SECTION")"

    {
      verify_lib_provenance "$ISSUE"
      stage_line "$SECTION" && verify_lib_emit "R5_DOC_STAGE_LINE=1" || verify_lib_emit "R5_DOC_STAGE_LINE=0"
      unlock_ref "$SECTION" && verify_lib_emit "R5_DOC_UNLOCK_REF=1" || verify_lib_emit "R5_DOC_UNLOCK_REF=0"
      franchise_closed "$SECTION" && verify_lib_emit "R5_DOC_FRANCHISE_CLOSED=1" || verify_lib_emit "R5_DOC_FRANCHISE_CLOSED=0"
      verify_lib_emit "R5_STALE_SELECTABLE_COOP=$STALE"
      echo "# negative pre-image: ui.md §3.10.2.1 pre-change table"
      stage_line "$PREFIX_SECTION" && verify_lib_emit "R5_NEG_PREFIX_STAGE_RED=0" || verify_lib_emit "R5_NEG_PREFIX_STAGE_RED=1"
      verify_lib_finish "$ISSUE"
    } >"$OUT"
    rc=$?
    ;;
esac

echo "ARTIFACT:$OUT" >&2
exit "$rc"
