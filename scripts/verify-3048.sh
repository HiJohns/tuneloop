#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3048.sh — evidence runner for #3048
#   首页价格模式切换服务端排序 + 50/页无限滚动 + 口径文档
#
# 用法：bash scripts/verify-3048.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3048/R1-doc-contract.txt
#       三份口径文档翻转（新口径命中 / 旧口径 0 命中）：
#       UI_DOC_NEW / UI_DOC_STALE / FRONTPAGE_DOC_NEW / FRONTPAGE_DOC_STALE /
#       H5WEAPP_DOC_NEW / H5WEAPP_DOC_STALE
#   r2  docs/evidence/3048/R2-js-contract.txt
#       夹具对照的纯函数契约（`node --test src/utils/homeSort3048.test.mjs`）：
#       FIXTURE_ROWS / FIXTURE_INTEGRITY / PRICE_MISMATCH / CACHE_KEY_MODE / DEAD_HELPERS
#   r3  docs/evidence/3048/R3-ui-home-sort.txt
#       H5 + weapp 渲染/交互（vitest，`render(` + `fireEvent` + `screen`）：
#       R1_PRICE_REQUESTS / R1_SORT_PARAM / R1_PAGE_SIZE / R2_ROLLBACK /
#       R4_CACHE_SAME_MODE / R4_CACHE_OTHER_MODE / R6_INVALIDATE /
#       R7_ORDER_FROM_SERVER / WEAPP_PARITY / RENDER_TOKENS / VITEST_EXIT
#   r4  docs/evidence/3048/R4-eslint.txt
#       定向 ESLint：ESLINT_NO_UNDEF / ESLINT_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），次行 GENERATED_AT_HEAD，
#     末行 `RESULT: PASS|FAIL`（verify_lib_finish 对账后给出）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值，不自定义 token 名。
#   * 重命令（node --test / vitest / eslint）经 scripts/heavy-run.sh（host 锁只覆盖命令本身）。
#   * 只用仓库内 fixture 与 mock，不连库、不连网络。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="02a80576347f6bb91fd0ade9f0fee2182b939393"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3048
FM_DIR="frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# Node 必须 >= 22.7（ESM syntax detection）：Taro v4 在 24 下构建有问题，
# 这里只跑 vitest / node --test，仍固定到 22。
pick_node() {
  local cand version
  for cand in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$cand" ] && [ -x "$cand" ] || continue
    version="$("$cand" -v 2>/dev/null || true)"
    case "$version" in
      v22.*|v23.*|v24.*) printf '%s\n' "$cand"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node >= 22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

# artifact 归因到本单 fix commit（默认 HEAD；FIX_REF 可覆盖，lib 会校验祖先）。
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

token() { # token NAME FILE [DEFAULT] — 从产物读取 NAME=value 的最后一次出现
  local name="$1" file="$2" fallback="${3:-0}" value
  # 直接输出（vitest/node 镜像文件）优先；TAP reporter 会给 stdout 加 `# ` 前缀，
  # 因此日志回退接受可选前缀。
  value="$(grep -hoE "^${name}=[0-9]+$" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  if [ -z "$value" ]; then
    value="$(grep -hoE "^# ?${name}=[0-9]+$" "$file" 2>/dev/null | tail -n 1 | sed 's/^# *//' | cut -d= -f2)"
  fi
  printf '%s\n' "${value:-$fallback}"
}

emit() { # emit NAME VALUE
  verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2
}

case "$MODE" in
  r1)
    UI_DOC="docs/spec/ui/ui.md"
    FRONTPAGE_DOC="docs/topics/frontpage.md"
    DIFF_DOC="docs/cases/h5-weapp-differences.md"

    ui_new=0
    if grep -q 'sort=price_asc' "$UI_DOC" && grep -q '50/页无限滚动' "$UI_DOC"; then ui_new=1; fi
    ui_stale=0
    if grep -q '全量 100/页' "$UI_DOC"; then ui_stale=1; fi

    front_new=0
    if grep -q 'sort=price_asc|price_desc' "$FRONTPAGE_DOC" \
       && grep -q '排序的\*\*唯一 owner 是服务端\*\*' "$FRONTPAGE_DOC" \
       && grep -q 'tenant|category_id|sort' "$FRONTPAGE_DOC"; then front_new=1; fi
    front_stale=0
    # 审计 Bug 2：同文件内与本单语义相反的表述也算 stale —— 已删除的
    # `sortHomeInstruments()` 导出树条目、以及「卡片与排序统一调用」的旧口径。
    if grep -qE '价格模式不分页加载|asc→desc 复用已拉取全量列表|`pageSize=100`|sortHomeInstruments\(\)|卡片与排序统一调用' "$FRONTPAGE_DOC"; then front_stale=1; fi

    diff_new=0
    if grep -q '服务端排序取数' "$DIFF_DOC"; then diff_new=1; fi
    diff_stale=0
    if grep -q '三态/价格口径/全量拉取' "$DIFF_DOC"; then diff_stale=1; fi

    emit UI_DOC_NEW "$ui_new"
    emit UI_DOC_STALE "$ui_stale"
    emit FRONTPAGE_DOC_NEW "$front_new"
    emit FRONTPAGE_DOC_STALE "$front_stale"
    emit H5WEAPP_DOC_NEW "$diff_new"
    emit H5WEAPP_DOC_STALE "$diff_stale"
    ;;

  r2)
    TEST_FILE="src/utils/homeSort3048.test.mjs"
    TOKEN_FILE="$WORK/tokens.txt"
    : > "$TOKEN_FILE"
    ( cd "$FM_DIR" && VERIFY_TOKEN_FILE="$TOKEN_FILE" heavy "$NODE" --test --test-reporter=tap "$TEST_FILE" ) \
      > "$WORK/node-test.log" 2>&1
    RC=$?
    cat "$WORK/node-test.log"
    cat "$TOKEN_FILE" > "$WORK/merged.txt"
    cat "$WORK/node-test.log" >> "$WORK/merged.txt"
    if [ "$RC" -ne 0 ]; then
      printf 'TEST_EXIT=%s\n' "$RC"
      # fail-closed：用例未通过 → 完整性不得判绿。
      emit FIXTURE_ROWS "$(token FIXTURE_ROWS "$WORK/merged.txt" 0)"
      emit FIXTURE_INTEGRITY 0
      emit PRICE_MISMATCH "$(token PRICE_MISMATCH "$WORK/merged.txt" 1)"
      emit CACHE_KEY_MODE "$(token CACHE_KEY_MODE "$WORK/merged.txt" 0)"
      emit DEAD_HELPERS "$(token DEAD_HELPERS "$WORK/merged.txt" 1)"
    else
      emit FIXTURE_ROWS "$(token FIXTURE_ROWS "$WORK/merged.txt" 0)"
      emit FIXTURE_INTEGRITY "$(token FIXTURE_INTEGRITY "$WORK/merged.txt" 0)"
      emit PRICE_MISMATCH "$(token PRICE_MISMATCH "$WORK/merged.txt" 1)"
      emit CACHE_KEY_MODE "$(token CACHE_KEY_MODE "$WORK/merged.txt" 0)"
      emit DEAD_HELPERS "$(token DEAD_HELPERS "$WORK/merged.txt" 1)"
    fi
    ;;

  r3)
    TEST_FILE="$FM_DIR/scripts/page-smoke/home-sort.test.jsx"
    TOKEN_FILE="$WORK/tokens.txt"
    : > "$TOKEN_FILE"
    ( cd "$FM_DIR" && VERIFY_TOKEN_FILE="$TOKEN_FILE" heavy "$NODE" node_modules/vitest/vitest.mjs run scripts/page-smoke/home-sort.test.jsx ) \
      > "$WORK/vitest.log" 2>&1
    VITEST_EXIT=$?
    tail -n 40 "$WORK/vitest.log"
    cat "$TOKEN_FILE" > "$WORK/merged.txt"
    cat "$WORK/vitest.log" >> "$WORK/merged.txt"

    # RENDER_TOKENS 由测试文件的真实出现次数派生（不手填）：DOM 断言必须来自渲染，
    # 不得退化为源码 grep。`captureRender(` 是 scripts/page-smoke/harness.jsx 的
    # @testing-library `render(` 包装，`fireEvent.` 是本仓既有的触发形态。
    render_calls="$(grep -cE 'captureRender\(|[^a-zA-Z]render\(' "$TEST_FILE" 2>/dev/null || true)"
    fire_calls="$(grep -c 'fireEvent\.' "$TEST_FILE" 2>/dev/null || true)"
    screen_hits="$(grep -c 'screen\.' "$TEST_FILE" 2>/dev/null || true)"
    if [ "${render_calls:-0}" -gt 0 ] && [ "${fire_calls:-0}" -gt 0 ] && [ "${screen_hits:-0}" -gt 0 ]; then
      RENDER_TOKENS=1
    else
      RENDER_TOKENS=0
    fi
    printf 'RENDER_CALLS=%s FIRE_EVENT_CALLS=%s SCREEN_CALLS=%s\n' \
      "${render_calls:-0}" "${fire_calls:-0}" "${screen_hits:-0}"

    emit R1_PRICE_REQUESTS "$(token R1_PRICE_REQUESTS "$WORK/merged.txt" -1)"
    emit R1_SORT_PARAM "$(token R1_SORT_PARAM "$WORK/merged.txt" 0)"
    emit R1_PAGE_SIZE "$(token R1_PAGE_SIZE "$WORK/merged.txt" 0)"
    emit R2_ROLLBACK "$(token R2_ROLLBACK "$WORK/merged.txt" 0)"
    emit R4_CACHE_SAME_MODE "$(token R4_CACHE_SAME_MODE "$WORK/merged.txt" 0)"
    emit R4_CACHE_OTHER_MODE "$(token R4_CACHE_OTHER_MODE "$WORK/merged.txt" 1)"
    emit R6_INVALIDATE "$(token R6_INVALIDATE "$WORK/merged.txt" 0)"
    emit R7_ORDER_FROM_SERVER "$(token R7_ORDER_FROM_SERVER "$WORK/merged.txt" 0)"
    emit WEAPP_PARITY "$(token WEAPP_PARITY "$WORK/merged.txt" 0)"
    emit RENDER_TOKENS "$RENDER_TOKENS"
    emit VITEST_EXIT "$VITEST_EXIT"
    ;;

  r4)
    LINT_FILES=(
      "src/utils/homeSort.js"
      "src/utils/homeListCache.js"
      "src/pages/Home.jsx"
      "src/pages-weapp/Home.jsx"
    )
    ( cd "$FM_DIR" && heavy "$NODE" node_modules/eslint/bin/eslint.js "${LINT_FILES[@]}" --format json ) \
      > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    ESLINT_EXIT=$?
    tail -n 20 "$WORK/eslint.err"
    if [ -s "$WORK/eslint.json" ]; then
      read -r NO_UNDEF ERRORS WARNINGS < <(python3 - "$WORK/eslint.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
no_undef = 0
errors = 0
warnings = 0
for entry in data:
    for message in entry.get("messages", []):
        if message.get("ruleId") == "no-undef":
            no_undef += 1
        if message.get("severity") == 2:
            errors += 1
        elif message.get("severity") == 1:
            warnings += 1
print(no_undef, errors, warnings)
PY
      )
    else
      NO_UNDEF=1
      ERRORS=1
      WARNINGS=0
    fi
    printf 'ESLINT_ERRORS=%s ESLINT_WARNINGS=%s\n' "${ERRORS:-1}" "${WARNINGS:-0}"
    emit ESLINT_NO_UNDEF "${NO_UNDEF:-1}"
    emit ESLINT_EXIT "$ESLINT_EXIT"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
