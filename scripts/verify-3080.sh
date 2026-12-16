#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3080.sh — evidence runner for #3080
#   首页分类行去掉「全部」并默认落第一个一级分类
#
# 用法：bash scripts/verify-3080.sh
#   一次调用产出本合同的三份产物（计划 §5 Evidence Contract）：
#     R1  docs/evidence/3080/R1-doc-contract.txt
#         UI_DOC_CATEGORY_DEFAULT / FRONTPAGE_DOC_CATEGORY_DEFAULT /
#         H5WEAPP_DOC_ROW / DOC_STALE_ALL_TAB / R1_NEGATIVE_PROBE
#     R2  docs/evidence/3080/R2-ui-default-category.txt
#         29 个 token（H5 + weapp 渲染/fetch 断言 + PARITY_DIFFS + VITEST_EXIT）
#     R3  docs/evidence/3080/R3-eslint.txt
#         ESLINT_NO_UNDEF / ESLINT_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * 重命令（vitest / eslint）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...` / `build:weapp`（P20）：全量由
#     Gate-Board #2450 承担。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2f2dd97b9c4532911390ab4d51a93e28ad324de4"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3080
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
  # audit Bug 2 / Observation: fix commits may be `feat(issue-3080)` or
  # `fix(issue-3080)`; matching only `^fix(...)` silently falls back to HEAD and
  # makes `build` drift from evidence.json when rerun on a later HEAD.
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

if ! verify_lib_provenance "$ISSUE" > tmp/provenance-$ISSUE.txt; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
GENERATED_AT_HEAD="$(git rev-parse HEAD)"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
# shellcheck disable=SC2064
trap "rm -rf '$WORK'" EXIT

R1_OUT="$OUT_DIR/R1-doc-contract.txt"
R2_OUT="$OUT_DIR/R2-ui-default-category.txt"
R3_OUT="$OUT_DIR/R3-eslint.txt"

UI_DOC="docs/spec/ui/ui.md"
FRONTPAGE_DOC="docs/topics/frontpage.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

node22_env() {
  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  # shellcheck disable=SC1091
  [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1
  command -v nvm >/dev/null 2>&1 && nvm use 22 >/dev/null 2>&1 || true
  node -v 2>/dev/null || echo unknown
}

# -----------------------------------------------------------------------------
# R1 — 口径文档同步（静态检测 + 负例探针）
# -----------------------------------------------------------------------------
doc_ui_hit() { # <file> → 1 when all new-clause markers are present
  local f="$1" hits=0
  grep -qF '首页分类行与默认分类（Home.jsx，#3080）' "$f" 2>/dev/null && hits=$((hits + 1))
  grep -qF '第一个一级分类' "$f" 2>/dev/null && hits=$((hits + 1))
  grep -qF '分类加载失败' "$f" 2>/dev/null && hits=$((hits + 1))
  grep -qF '该分类暂无可用乐器' "$f" 2>/dev/null && hits=$((hits + 1))
  [ "$hits" -eq 4 ] && printf '1\n' || printf '0\n'
}

doc_frontpage_hit() { # <file>
  local f="$1" hits=0
  grep -qF '### 2.7 首页分类行与默认分类（#3080）' "$f" 2>/dev/null && hits=$((hits + 1))
  grep -qF '默认分类**不写入 URL**' "$f" 2>/dev/null && hits=$((hits + 1))
  grep -qF '分类加载失败' "$f" 2>/dev/null && hits=$((hits + 1))
  grep -qF '该分类暂无可用乐器' "$f" 2>/dev/null && hits=$((hits + 1))
  [ "$hits" -eq 4 ] && printf '1\n' || printf '0\n'
}

doc_diff_hit() { # <file>
  local f="$1" line
  line="$(grep -F '#3080' "$f" 2>/dev/null | grep -F '页面实例 state' | grep -F '?category_id=' | head -1)"
  [ -n "$line" ] && printf '1\n' || printf '0\n'
}

stale_all_tab_count() { # total hits of the retired wording across the three docs
  local total=0 n
  for f in "$UI_DOC" "$FRONTPAGE_DOC" "$DIFF_DOC"; do
    for needle in '分类行首项为「全部」' '分类栏首项为「全部」' '分类名首项为「全部」'; do
      n="$(grep -cF "$needle" "$f" 2>/dev/null || true)"
      case "${n:-}" in ''|*[!0-9]*) n=0 ;; esac
      total=$((total + n))
    done
  done
  printf '%s\n' "$total"
}

UI_HIT="$(doc_ui_hit "$UI_DOC")"
FRONTPAGE_HIT="$(doc_frontpage_hit "$FRONTPAGE_DOC")"
DIFF_HIT="$(doc_diff_hit "$DIFF_DOC")"
STALE_HITS="$(stale_all_tab_count)"

# 负例探针：删掉 ui.md 里本单新增的整段后再跑同一检测器，必须翻红，
# 否则说明检测器命中的是别的段落（绿是假绿）。
STRIPPED="$WORK/ui-stripped.md"
awk '
  /^#### 首页分类行与默认分类/ { skip = 1; next }
  skip && /^#### / { skip = 0 }
  skip && /^### / { skip = 0 }
  skip && /^## / { skip = 0 }
  !skip { print }
' "$UI_DOC" > "$STRIPPED"
STRIPPED_HIT="$(doc_ui_hit "$STRIPPED")"
NEG_PROBE=0
[ "$STRIPPED_HIT" = "0" ] && [ "$UI_HIT" = "1" ] && NEG_PROBE=1

{
  cat tmp/provenance-$ISSUE.txt
  printf 'GENERATED_AT_HEAD=%s\n' "$GENERATED_AT_HEAD"
  printf 'UI_DOC_CATEGORY_DEFAULT=%s\n' "$UI_HIT"
  printf 'FRONTPAGE_DOC_CATEGORY_DEFAULT=%s\n' "$FRONTPAGE_HIT"
  printf 'H5WEAPP_DOC_ROW=%s\n' "$DIFF_HIT"
  printf 'DOC_STALE_ALL_TAB=%s\n' "$STALE_HITS"
  printf 'R1_NEGATIVE_PROBE=%s\n' "$NEG_PROBE"
} > "$R1_OUT"
echo "# R1 detectors: ui=$UI_HIT frontpage=$FRONTPAGE_HIT diff=$DIFF_HIT stale=$STALE_HITS negative_probe=$NEG_PROBE (stripped=$STRIPPED_HIT)"

# -----------------------------------------------------------------------------
# R2 — 渲染 / 取数门控 / 空态 / URL 语义，H5 + weapp 同一 vitest 运行
# -----------------------------------------------------------------------------
TOKEN_FILE="$WORK/tokens-r2.txt"
: > "$TOKEN_FILE"
# 审计 Bug 2：`VITEST_EXIT` 必须同时覆盖**新增**测试与**被翻转的既有夹具**
# （`home-sort.test.jsx` 的 F1–F5 — 计划 §3 B5 承诺）。
TEST_FILES=(
  "scripts/page-smoke/home-default-category-3080.test.jsx"
  "scripts/page-smoke/home-sort.test.jsx"
)
VITEST_EXIT=2
if [ -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    VERIFY_TOKEN_FILE="$TOKEN_FILE" heavy ./node_modules/.bin/vitest run --config vitest.config.js "${TEST_FILES[@]}"
  ) > "$WORK/vitest.log" 2>&1
  VITEST_EXIT=$?
else
  echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found — run npm ci in frontend-mobile" >&2
fi
# vitest 的 stdout 可能被并行用例交错，token 以 VERIFY_TOKEN_FILE 镜像为准；
# 日志作为兜底（镜像写入失败时仍能取到）。
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }
strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
[ -s "$TOKEN_FILE" ] || grep -E '^[A-Z][A-Z0-9_]*=[0-9]+$' "$WORK/vitest.clean.log" > "$TOKEN_FILE" || true

token_value() { # <NAME> [default]
  local name="$1" fallback="${2:-0}" value
  value="$(grep -oE "^${name}=[0-9]+$" "$TOKEN_FILE" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

{
  cat tmp/provenance-$ISSUE.txt
  printf 'GENERATED_AT_HEAD=%s\n' "$GENERATED_AT_HEAD"
  for name in \
    H5_NO_ALL_TAB H5_FIRST_ITEM_DEFAULT H5_DEFAULT_REQUEST_HAS_CATEGORY \
    H5_ONLY_ONE_LIST_REQUEST H5_INSTRUMENTS_BEFORE_CATEGORIES H5_SKELETON_BARS \
    H5_FAIL_FALLBACK_NO_CATEGORY H5_FAIL_HINT H5_FAIL_LIST_NONEMPTY \
    H5_EMPTY_CATEGORY_NO_REQUEST H5_EMPTY_CATEGORY_TEXT \
    H5_EMPTY_CATEGORY_INSTRUMENTS_TEXT H5_SUBMENU_ALL_KEPT \
    H5_URL_DEFAULT_EMPTY H5_URL_CLICK_WRITTEN H5_URL_DEEP_LINK H5_INVALID_URL_FALLS_BACK \
    WEAPP_NO_ALL_TAB WEAPP_FIRST_ITEM_DEFAULT WEAPP_DEFAULT_REQUEST_HAS_CATEGORY \
    WEAPP_INSTRUMENTS_BEFORE_CATEGORIES WEAPP_SKELETON_BARS \
    WEAPP_FAIL_FALLBACK_NO_CATEGORY WEAPP_FAIL_HINT \
    WEAPP_EMPTY_CATEGORY_TEXT WEAPP_EMPTY_CATEGORY_NO_REQUEST WEAPP_SUBMENU_ALL_KEPT \
    PARITY_DIFFS
  do
    printf '%s=%s\n' "$name" "$(token_value "$name" 0)"
  done
  printf 'VITEST_EXIT=%s\n' "$VITEST_EXIT"
} > "$R2_OUT"
if [ "$VITEST_EXIT" -ne 0 ]; then
  echo "--- vitest output (tail) ---" >&2
  tail -40 "$WORK/vitest.clean.log" >&2
fi

# -----------------------------------------------------------------------------
# R3 — 定向 ESLint（no-undef 必须为 0）
# -----------------------------------------------------------------------------
ESLINT_TARGETS=(
  "src/pages/Home.jsx"
  "src/pages-weapp/Home.jsx"
  "scripts/page-smoke/home-default-category-3080.test.jsx"
  "scripts/page-smoke/home-sort.test.jsx"
)
ESLINT_EXIT=2
if [ -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/eslint "${ESLINT_TARGETS[@]}"
  ) > "$WORK/eslint.log" 2>&1
  ESLINT_EXIT=$?
else
  echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found — run npm ci in frontend-mobile" >&2
fi
strip_ansi "$WORK/eslint.log" > "$WORK/eslint.clean.log"
ESLINT_NO_UNDEF="$(grep -oE 'no-undef' "$WORK/eslint.clean.log" | wc -l | tr -d ' ')"
case "${ESLINT_NO_UNDEF:-}" in ''|*[!0-9]*) ESLINT_NO_UNDEF=0 ;; esac

{
  cat tmp/provenance-$ISSUE.txt
  printf 'GENERATED_AT_HEAD=%s\n' "$GENERATED_AT_HEAD"
  printf 'ESLINT_NO_UNDEF=%s\n' "$ESLINT_NO_UNDEF"
  printf 'ESLINT_EXIT=%s\n' "$ESLINT_EXIT"
} > "$R3_OUT"
if [ "$ESLINT_EXIT" -ne 0 ]; then
  echo "--- eslint output (tail) ---" >&2
  tail -30 "$WORK/eslint.clean.log" >&2
fi

# -----------------------------------------------------------------------------
# 对账 + 每份产物的末行 RESULT
# -----------------------------------------------------------------------------
FINISH_OUT="$(verify_lib_finish "$ISSUE")"
FINISH_RC=$?
printf '%s\n' "$FINISH_OUT"
RESULT_LINE="RESULT: FAIL"
[ "$FINISH_RC" = "0" ] && RESULT_LINE="RESULT: PASS"
for f in "$R1_OUT" "$R2_OUT" "$R3_OUT"; do
  printf '%s\n' "$RESULT_LINE" >> "$f"
done
exit "$FINISH_RC"
