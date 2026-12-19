#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3574.sh — evidence runner for #3574
#   AppDialog/DialogHost 弹窗展示约 1.5s 后自动消失（fallback 超时未在宿主接管时清除）
#
# 用法：bash scripts/verify-3574.sh <r1|r2|r3|r4> [<row> ...]
#   r1  docs/evidence/3574/R1-confirm-persist.txt
#       vitest jsdom 真实 render/fireEvent：宿主接管的 confirm 展示超过 3s 仍在，
#       promise 未 settle、onTimeout 未调用；取消/确定分别 resolve false/true。
#   r2  docs/evidence/3574/R2-alert-queue-toast.txt
#       vitest jsdom 真实 render/fireEvent：alert 持久、队列第二项排队期不误杀、
#       轮到后仍持久、toast duration 自动消失。
#   r3  docs/evidence/3574/R3-fallback-no-host-unmount.txt
#       vitest jsdom 真实 render/unmount：无宿主 1500ms fallback、显式 timeoutMs、
#       宿主卸载后 release 并恢复 fallback。
#   r4  docs/evidence/3574/R4-regression-build.txt
#       源码静态接线断言 + 变更源文件 ESLint（no-undef=0）+ 定向 vitest 回归
#       （新测试 + 4 个既有 dialog 测试）+ fresh build:h5/build:weapp + wxml 探针。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是 docs/evidence/3574/plan.md 合同）。
#   * 重命令（vitest / ESLint / build:h5 / build:weapp）经 heavy-run.sh --scope host
#     单条持锁；Node 22 自动探测；缺失 → exit 2 基础设施错误。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3574.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3574.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3574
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

# #3434: fix commit 是不可变 pin，禁止由历史反推（值取自 docs/evidence/3574/ provenance）。
FIX_COMMIT_PIN="9b8b2b0f09dcae236e074cb1fbc54c6bf523af93"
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
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null \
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

row_r1() {
  local log="$WORK/r1-vitest.log" rc failed=0 token
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/app-dialog-persist-3574.test.jsx -t "R1 "
  ) > "$log" 2>&1
  rc=$?
  info "r1 vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E '^D3574_[A-Z0-9_]+=' || true

  local tokens=(
    D3574_CONFIRM_VISIBLE_1800 D3574_CONFIRM_VISIBLE_3000
    D3574_CONFIRM_UNRESOLVED_3000 D3574_CONFIRM_ON_TIMEOUT_NOT_CALLED
    D3574_CONFIRM_CANCEL_FALSE D3574_CONFIRM_OK_TRUE
    D3574_CONFIRM_PREMATURE_DISMISS
  )
  local expected=(
    1 1 1 1 1 1 0
  )
  local i
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    emit "$token" "$(tok "$log" "$token")"
    expect "$token" "$(tok "$log" "$token")" "${expected[$i]}" || failed=1
  done
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

row_r2() {
  local log="$WORK/r2-vitest.log" rc failed=0 token
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/app-dialog-persist-3574.test.jsx -t "R2 "
  ) > "$log" 2>&1
  rc=$?
  info "r2 vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E '^D3574_[A-Z0-9_]+=' || true

  local tokens=(
    D3574_ALERT_VISIBLE_3000 D3574_ALERT_OK_UNDEFINED
    D3574_QUEUE_FIRST_VISIBLE_3000 D3574_QUEUE_SECOND_HIDDEN
    D3574_QUEUE_SECOND_UNRESOLVED D3574_QUEUE_SECOND_VISIBLE_3000
    D3574_QUEUE_SECOND_OK_TRUE D3574_TOAST_VISIBLE_HALF
    D3574_TOAST_AUTO_DISMISS
  )
  local expected=(1 1 1 1 1 1 1 1 1)
  local i
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    emit "$token" "$(tok "$log" "$token")"
    expect "$token" "$(tok "$log" "$token")" "${expected[$i]}" || failed=1
  done
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

row_r3() {
  local log="$WORK/r3-vitest.log" rc failed=0 token
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/app-dialog-persist-3574.test.jsx -t "R3 "
  ) > "$log" 2>&1
  rc=$?
  info "r3 vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E '^D3574_[A-Z0-9_]+=' || true

  local tokens=(
    D3574_NO_HOST_NOT_BEFORE_1500 D3574_NO_HOST_DEFAULT_FALLBACK
    D3574_NO_HOST_ON_TIMEOUT_RESULT D3574_EXPLICIT_TIMEOUT_FALLBACK
    D3574_UNMOUNT_VISIBLE_BEFORE D3574_UNMOUNT_RELEASE_FALLBACK
  )
  local expected=(1 1 1 1 1 1)
  local i
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    emit "$token" "$(tok "$log" "$token")"
    expect "$token" "$(tok "$log" "$token")" "${expected[$i]}" || failed=1
  done
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

row_r4() {
  local failed=0
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi
  local src="$MOBILE_DIR/src/components/AppDialog.jsx"
  local util="$MOBILE_DIR/src/utils/dialogHostQueue.mjs"

  # 1) 源码静态接线断言
  local uses_helper=0 claims_owner=0
  if grep -Fq "from '../utils/dialogHostQueue.mjs'" "$src" \
     && grep -Fq 'DIALOG_HOST_TIMEOUT_MS' "$src" \
     && grep -Fq 'shouldFallbackOnTimeout' "$src"; then
    uses_helper=1
  fi
  if grep -Fq 'function claimDialogItem' "$src" \
     && grep -Fq 'function releaseDialogItem' "$src" \
     && grep -Fq 'item.consumed = true' "$src" \
     && grep -Fq 'clearTimeout(item.timer)' "$src" \
     && grep -Fq 'item.owner = owner' "$src"; then
    claims_owner=1
  fi

  # 2) 变更源文件 ESLint（no-undef=0）
  local eslint_json="$WORK/eslint.json" eslint_rc=0 eslint_undef='-'
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/eslint src/components/AppDialog.jsx src/utils/dialogHostQueue.mjs -f json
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
  info "r4 eslint_exit=$eslint_rc no_undef=$eslint_undef"

  # 3) 定向 vitest 回归（新测试 + 4 个既有 dialog 测试）
  local vitest_log="$WORK/r4-vitest.log" vitest_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/app-dialog-persist-3574.test.jsx \
      scripts/page-smoke/app-dialog-2415.test.jsx \
      scripts/page-smoke/dialog-host-2437.test.jsx \
      scripts/page-smoke/dialog-fallback-2431.test.jsx \
      scripts/page-smoke/payment-repair-success-3405.test.jsx
  ) > "$vitest_log" 2>&1
  vitest_rc=$?
  info "r4 vitest_exit=$vitest_rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$vitest_log" | grep -E '^(.*Test Files  .*|.*Tests  .*)$' | tail -5 || true

  # 4) fresh build:h5
  local h5_log="$WORK/r4-h5.log" h5_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:h5
  ) > "$h5_log" 2>&1
  h5_rc=$?
  info "r4 h5_build_exit=$h5_rc"
  tail -n 5 "$h5_log" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' || true

  # 5) fresh build:weapp + wxml 原生 HTML 探针
  local weapp_log="$WORK/r4-weapp.log" weapp_rc=0 raw_count='-'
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
  info "r4 weapp_build_exit=$weapp_rc raw_html_files=$raw_count"

  emit D3574_SRC_USES_FALLBACK_HELPER "$uses_helper"
  emit D3574_SRC_CLAIMS_HOST_OWNERSHIP "$claims_owner"
  emit D3574_ESLINT_EXIT "$eslint_rc"
  emit D3574_ESLINT_UNDEF "$eslint_undef"
  emit D3574_VITEST_EXIT "$vitest_rc"
  emit D3574_H5_BUILD_EXIT "$h5_rc"
  emit D3574_WEAPP_BUILD_EXIT "$weapp_rc"
  emit D3574_WEAPP_RAW_HTML_COUNT "$raw_count"

  expect D3574_SRC_USES_FALLBACK_HELPER "$uses_helper" 1 || failed=1
  expect D3574_SRC_CLAIMS_HOST_OWNERSHIP "$claims_owner" 1 || failed=1
  expect D3574_ESLINT_EXIT "$eslint_rc" 0 || failed=1
  expect D3574_ESLINT_UNDEF "$eslint_undef" 0 || failed=1
  expect D3574_VITEST_EXIT "$vitest_rc" 0 || failed=1
  expect D3574_H5_BUILD_EXIT "$h5_rc" 0 || failed=1
  expect D3574_WEAPP_BUILD_EXIT "$weapp_rc" 0 || failed=1
  expect D3574_WEAPP_RAW_HTML_COUNT "$raw_count" 0 || failed=1
  return "$failed"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-confirm-persist.txt" ;;
    r2) artifact="$OUT_DIR/R2-alert-queue-toast.txt" ;;
    r3) artifact="$OUT_DIR/R3-fallback-no-host-unmount.txt" ;;
    r4) artifact="$OUT_DIR/R4-regression-build.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac

  : > "$BODY"
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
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
  printf '%s\n' "$RESULT_LINE" >> "$artifact"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$artifact"
  if [ "$row_rc" -ne 0 ] || [ "$FINISH_RC" -ne 0 ]; then rc_all=1; fi
done

exit "$rc_all"
