#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3631.sh — evidence runner for #3631
#   weapp 确认订单页担保人表单布局重叠修复：
#   R1 状态行/切换行独立 block 行  R2 三上传槽纵向全宽
#   R3 weapp 功能回归  R4 H5 回归  R5 ESLint+双端构建+wxml 探针
#   R6 文档布局口径与 A35 可接受差异
#
# 用法：bash scripts/verify-3631.sh <r1|r2|r3|r4|r5|r6|all> [<row> ...]
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 唯一源是 docs/evidence/3631/plan.md 合同）。
#   * 重命令经 heavy-run.sh --scope host 单条持锁；Node 22 自动探测；缺失 →
#     MISSING_INFRA exit 2。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6); shift ;;
    r1|r2|r3|r4|r5|r6) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3631.sh <r1|r2|r3|r4|r5|r6|all> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3631.sh <r1|r2|r3|r4|r5|r6|all> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3631
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit 是不可变 pin，禁止由历史反推（值取自 docs/evidence/3631/ provenance）。
FIX_COMMIT_PIN="4cc1513fbdfb1ad2ee48a9a6a5f99f2125af24a3"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || {
  echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2
  exit 2
}
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body"

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

emit() {
  if ! verify_lib_emit "$1=$2" >> "$BODY"; then
    echo "EMIT_FAILED:$1=$2" >&2
  fi
}
info() { printf '# %s\n' "$*" >> "$BODY"; }

tok() { # tok <file> <TOKEN>
  local value
  value="$(sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1" 2>/dev/null \
    | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" \
    | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

expect() { # expect <TOKEN> <actual> <expected>
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

row_vitest_tokens() { # <row> <prefix> <log> <rc> <tokens...>
  local row="$1" prefix="$2" log="$3" rc="$4"
  shift 4
  local failed=0 token expected name actual
  info "$row vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E "^${prefix}_[A-Z0-9_]+=[0-9-]+$" \
    | awk '!seen[$0]++' >> "$BODY" || true
  if [ "$rc" != "0" ]; then
    info "$row failure tail:"
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 40 | sed 's/^/# /' || true
  fi
  for token in "$@"; do
    name="${token%%=*}"
    expected="${token#*=}"
    actual="$(grep -oE "^${name}=[0-9-]+$" "$BODY" 2>/dev/null | tail -n 1 | cut -d= -f2)"
    actual="${actual:--}"
    expect "$name" "$actual" "$expected" || failed=1
  done
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

row_r1() {
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  local log="$WORK/r1-vitest.log" rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx -t 'R1'
  ) > "$log" 2>&1
  rc=$?
  row_vitest_tokens r1 R1 "$log" "$rc" \
    R1_RENDER=1 R1_STATUS_SEPARATE_ROW=1 R1_STATUS_ABOVE_TOGGLE=1 \
    R1_ROWS_HAVE_SPACING=1 R1_NEGATIVE_RED=1 R1_OK=1
}

row_r2() {
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  local log="$WORK/r2-vitest.log" rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx -t 'R2'
  ) > "$log" 2>&1
  rc=$?
  row_vitest_tokens r2 R2 "$log" "$rc" \
    R2_RENDER=1 R2_SLOTS_CONTAINER_COLUMN=1 R2_SLOTS_FULL_WIDTH=1 \
    R2_NO_30_PERCENT=1 R2_SLOTS_CLICKABLE=1 R2_NEGATIVE_RED=1 R2_OK=1
}

row_r3() {
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  local log="$WORK/r3-vitest.log" rc=0 failed=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/guarantor-layout-weapp-3631.test.jsx \
      scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx \
      scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx
  ) > "$log" 2>&1
  rc=$?
  info "r3 vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E '^(.*Test Files  .*|.*Tests  .*)$' | tail -5 | sed 's/^/# /' || true
  if [ "$rc" != "0" ]; then
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 40 | sed 's/^/# /' || true
  fi
  local ok=0
  [ "$rc" = "0" ] && ok=1
  emit R3_VITEST_EXIT "$rc"
  emit R3_OK "$ok"
  expect R3_VITEST_EXIT "$rc" 0 || failed=1
  expect R3_OK "$ok" 1 || failed=1
  return "$failed"
}

row_r4() {
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  local log="$WORK/r4-vitest.log" rc=0 failed=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx \
      scripts/page-smoke/guarantee-contract-h5-3520.test.jsx
  ) > "$log" 2>&1
  rc=$?
  info "r4 h5_vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E '^(.*Test Files  .*|.*Tests  .*)$' | tail -5 | sed 's/^/# /' || true
  if [ "$rc" != "0" ]; then
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 40 | sed 's/^/# /' || true
  fi
  local unchanged=0
  if git diff --quiet origin/develop -- frontend-mobile/src/pages/Checkout.jsx 2>/dev/null; then
    unchanged=1
  fi
  info "r4 h5_source_unchanged=$unchanged"
  local ok=0
  [ "$rc" = "0" ] && [ "$unchanged" = "1" ] && ok=1
  emit R4_H5_VITEST_EXIT "$rc"
  emit R4_H5_SOURCE_UNCHANGED "$unchanged"
  emit R4_OK "$ok"
  expect R4_H5_VITEST_EXIT "$rc" 0 || failed=1
  expect R4_H5_SOURCE_UNCHANGED "$unchanged" 1 || failed=1
  expect R4_OK "$ok" 1 || failed=1
  return "$failed"
}

row_r5() {
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  local failed=0

  local eslint_json="$WORK/eslint.json" eslint_rc=0 eslint_undef='-'
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/eslint src/pages-weapp/Checkout.jsx -f json
  ) > "$eslint_json" 2> "$WORK/eslint.err"
  eslint_rc=$?
  eslint_undef="$(python3 - "$eslint_json" 2>/dev/null <<'PY' || echo '-'
import json
import sys
try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
count = sum(1 for entry in data for message in entry.get('messages', [])
            if message.get('ruleId') == 'no-undef')
print(count)
PY
)"
  info "r5 eslint_exit=$eslint_rc no_undef=$eslint_undef"

  local h5_log="$WORK/r5-h5.log" h5_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:h5
  ) > "$h5_log" 2>&1
  h5_rc=$?
  info "r5 h5_build_exit=$h5_rc"
  tail -n 5 "$h5_log" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | sed 's/^/# /' || true

  local weapp_log="$WORK/r5-weapp.log" weapp_rc=0 raw_count='-'
  rm -rf "$MOBILE_DIR/dist-weapp"
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:weapp
  ) > "$weapp_log" 2>&1
  weapp_rc=$?
  if [ -d "$MOBILE_DIR/dist-weapp" ]; then
    raw_count="$(find "$MOBILE_DIR/dist-weapp" -type f -name '*.wxml' ! -name 'base.wxml' \
      -exec grep -lE '<(div|span|img|button|input|textarea|p|select|a)\b' {} + 2>/dev/null \
      | wc -l | tr -d ' ')"
    [ -n "$raw_count" ] || raw_count=0
  fi
  info "r5 weapp_build_exit=$weapp_rc raw_html_files=$raw_count"
  if [ "$weapp_rc" != "0" ]; then
    tail -n 20 "$weapp_log" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | sed 's/^/# /' || true
  fi

  local ok=0
  if [ "$eslint_undef" = "0" ] && [ "$h5_rc" = "0" ] && [ "$weapp_rc" = "0" ] && [ "$raw_count" = "0" ]; then
    ok=1
  fi
  emit R5_ESLINT_UNDEF "$eslint_undef"
  emit R5_H5_BUILD_EXIT "$h5_rc"
  emit R5_WEAPP_BUILD_EXIT "$weapp_rc"
  emit R5_WEAPP_RAW_HTML_COUNT "$raw_count"
  emit R5_OK "$ok"
  expect R5_ESLINT_UNDEF "$eslint_undef" 0 || failed=1
  expect R5_H5_BUILD_EXIT "$h5_rc" 0 || failed=1
  expect R5_WEAPP_BUILD_EXIT "$weapp_rc" 0 || failed=1
  expect R5_WEAPP_RAW_HTML_COUNT "$raw_count" 0 || failed=1
  expect R5_OK "$ok" 1 || failed=1
  return "$failed"
}

UI_DOC="docs/spec/ui/ui.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

ui_doc_ok() { # <file>
  local f="$1"
  [ -f "$f" ] \
    && grep -Fq '担保人新增表单布局口径（#3631）' "$f" \
    && grep -Fq '纵向逐行排列、每槽宽度 100%' "$f" \
    && grep -Fq '不得沿用同行 30% 宽布局' "$f" \
    && grep -Fq '独立 block 行并位于「+ 新增担保人 / − 收起」切换行上方' "$f" \
    && grep -Fq '不得作为相邻 inline Text 叠放' "$f"
}

diff_doc_ok() { # <file>
  local f="$1"
  [ -f "$f" ] \
    && grep -Fq '| A35 | 确认订单页担保人表单布局（#3631） |' "$f" \
    && grep -Fq 'weapp 三上传槽纵向逐行（容器 `flexDirection: column`、每槽 `width:100%`）' "$f" \
    && grep -Fq '独立 block 行位于「+ 新增担保人 / − 收起」切换行上方' "$f" \
    && grep -Fq 'H5 不回归' "$f"
}

row_r6() {
  local failed=0 ui=0 diff=0 neg=0 ok=0
  ui_doc_ok "$UI_DOC" && ui=1
  diff_doc_ok "$DIFF_DOC" && diff=1

  # Negative: copies under tmp/ with the #3631 sentence / A35 row removed must fail the detectors.
  grep -v '担保人新增表单布局口径（#3631）' "$UI_DOC" > "$WORK/neg-ui-3631.md" 2>/dev/null || true
  grep -v '| A35 | 确认订单页担保人表单布局（#3631） |' "$DIFF_DOC" > "$WORK/neg-diff-3631.md" 2>/dev/null || true
  local neg_ui_ok=0 neg_diff_ok=0
  ui_doc_ok "$WORK/neg-ui-3631.md" && neg_ui_ok=1
  diff_doc_ok "$WORK/neg-diff-3631.md" && neg_diff_ok=1
  if [ "$ui" = "1" ] && [ "$diff" = "1" ] && [ "$neg_ui_ok" = "0" ] && [ "$neg_diff_ok" = "0" ]; then
    neg=1
  fi
  if [ "$ui" = "1" ] && [ "$diff" = "1" ] && [ "$neg" = "1" ]; then ok=1; fi

  emit R6_UI_DOC_LAYOUT "$ui"
  emit R6_DIFF_DOC_A35 "$diff"
  emit R6_NEG_DETECTOR "$neg"
  emit R6_OK "$ok"
  expect R6_UI_DOC_LAYOUT "$ui" 1 || failed=1
  expect R6_DIFF_DOC_A35 "$diff" 1 || failed=1
  expect R6_NEG_DETECTOR "$neg" 1 || failed=1
  expect R6_OK "$ok" 1 || failed=1
  return "$failed"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-status-toggle-rows.txt" ;;
    r2) artifact="$OUT_DIR/R2-photo-slots-stack.txt" ;;
    r3) artifact="$OUT_DIR/R3-weapp-functional-regression.txt" ;;
    r4) artifact="$OUT_DIR/R4-h5-regression.txt" ;;
    r5) artifact="$OUT_DIR/R5-build-lint-probe.txt" ;;
    r6) artifact="$OUT_DIR/R6-docs-layout.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac

  : > "$BODY"
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    r6) row_r6 ;;
  esac
  row_rc=$?

  {
    verify_lib_provenance "$ISSUE"
    cat "$BODY"
  } > "$artifact"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?
  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  if [ "$row_rc" -ne 0 ]; then
    RESULT_LINE="RESULT: FAIL"
  fi
  printf '%s\n' "$RESULT_LINE" >> "$artifact"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$artifact"
  if [ "$row_rc" -ne 0 ] || [ "$FINISH_RC" -ne 0 ]; then rc_all=1; fi
done

exit "$rc_all"
