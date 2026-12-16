#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3065.sh — evidence runner for #3065
#   自动核身被微信平台拦截：失败原因不再伪装成「取消」+ 人工通道兜底
#
# 用法：bash scripts/verify-3065.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3065/R1-classify.txt
#       失败分类单出口表驱动单测（7 条 fixture，纯函数，零渲染）：
#       CLASSIFY_CASES / CLASSIFY_CANCEL_OK / CLASSIFY_BLOCKED_OK / CLASSIFY_FAILED_OK /
#       CLASSIFY_EMPTY_OK / CLASSIFY_RAW_LEAK / CLASSIFY_VITEST_EXIT
#   r2  docs/evidence/3065/R2-render-blocked.txt
#       jsdom 真实 `render(` FaceVerify + startEid 桩接后注入平台限制串：
#       FY_BLOCKED_CARD / FY_BLOCKED_REASON / FY_MANUAL_CTA / FY_MANUAL_CHANNEL /
#       FY_AUTO_FORM_HIDDEN / FY_EXIT_KEPT / RENDER_VITEST_EXIT
#   r3  docs/evidence/3065/R3-render-cancel.txt
#       同一夹具注入「取消」与「未知失败」两个反例（有鉴别力）：
#       FY_CANCEL_TOAST / FY_CANCEL_NO_CARD / FY_CANCEL_NO_CTA / FY_UNKNOWN_TOAST /
#       FY_UNKNOWN_CTA / CANCEL_VITEST_EXIT
#   r4  docs/evidence/3065/R4-weapp-artifact.txt
#       weapp 构建产物探针（Node 22 + `npm run build:weapp`）：
#       BUILD_WEAPP_EXIT / WEAPP_WXML_RAW_HTML / WEAPP_WXML_CTA / WEAPP_WXML_BLOCKED
#   r5  docs/evidence/3065/R5-docs.txt
#       规格/用例口径静态断言：
#       DOC_UI_AUTO_DEFAULT / DOC_UI_FALLBACK / DOC_UI_COPY / DOC_CASES_FALLBACK
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * 重命令（vitest / build:weapp）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ff149a2e4c1da40314d2a084fe194c41dc1a2d82"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3065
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

# vit_token NAME LOG [DEFAULT] — vitest 用例 stdout 里的 `NAME=value`
vit_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "^${name}=[0-9]+$" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# node22_env — Taro v4 需要 Node 22（Node 24 下 ESM 报错）。
node22_env() {
  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  # shellcheck disable=SC1091
  [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1
  command -v nvm >/dev/null 2>&1 && nvm use 22 >/dev/null 2>&1 || true
  node -v 2>/dev/null || echo unknown
}

# run_vitest <relative-test-file> <log> — 缺少基础设施时显式判红（不得 skip 过绿）。
run_vitest() {
  local test_file="$1" log="$2"
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found — run npm ci in frontend-mobile" >&2
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$test_file"
  ) > "$log" 2>&1
}

case "$MODE" in
  r1)
    TEST_FILE="scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx"
    run_vitest "$TEST_FILE" "$WORK/vitest.log"
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(CLASSIFY_)" "$WORK/vitest.clean.log" | tail -10

    emit CLASSIFY_CASES "$(vit_token CLASSIFY_CASES "$WORK/vitest.clean.log" 0)"
    emit CLASSIFY_CANCEL_OK "$(vit_token CLASSIFY_CANCEL_OK "$WORK/vitest.clean.log" 0)"
    emit CLASSIFY_BLOCKED_OK "$(vit_token CLASSIFY_BLOCKED_OK "$WORK/vitest.clean.log" 0)"
    emit CLASSIFY_FAILED_OK "$(vit_token CLASSIFY_FAILED_OK "$WORK/vitest.clean.log" 0)"
    emit CLASSIFY_EMPTY_OK "$(vit_token CLASSIFY_EMPTY_OK "$WORK/vitest.clean.log" 0)"
    emit CLASSIFY_RAW_LEAK "$(vit_token CLASSIFY_RAW_LEAK "$WORK/vitest.clean.log" 1)"
    emit CLASSIFY_VITEST_EXIT "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      strip_ansi "$WORK/vitest.log" | tail -40 >&2
    fi
    ;;

  r2|r3)
    TEST_FILE="scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx"
    run_vitest "$TEST_FILE" "$WORK/vitest.log"
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(FY_)" "$WORK/vitest.clean.log" | tail -10

    if [ "$MODE" = "r2" ]; then
      emit FY_BLOCKED_CARD "$(vit_token FY_BLOCKED_CARD "$WORK/vitest.clean.log" 0)"
      emit FY_BLOCKED_REASON "$(vit_token FY_BLOCKED_REASON "$WORK/vitest.clean.log" 0)"
      emit FY_MANUAL_CTA "$(vit_token FY_MANUAL_CTA "$WORK/vitest.clean.log" 0)"
      emit FY_MANUAL_CHANNEL "$(vit_token FY_MANUAL_CHANNEL "$WORK/vitest.clean.log" 0)"
      emit FY_AUTO_FORM_HIDDEN "$(vit_token FY_AUTO_FORM_HIDDEN "$WORK/vitest.clean.log" 0)"
      emit FY_EXIT_KEPT "$(vit_token FY_EXIT_KEPT "$WORK/vitest.clean.log" 0)"
      emit RENDER_VITEST_EXIT "$VITEST_EXIT"
    else
      emit FY_CANCEL_TOAST "$(vit_token FY_CANCEL_TOAST "$WORK/vitest.clean.log" 0)"
      emit FY_CANCEL_NO_CARD "$(vit_token FY_CANCEL_NO_CARD "$WORK/vitest.clean.log" 0)"
      emit FY_CANCEL_NO_CTA "$(vit_token FY_CANCEL_NO_CTA "$WORK/vitest.clean.log" 0)"
      emit FY_UNKNOWN_TOAST "$(vit_token FY_UNKNOWN_TOAST "$WORK/vitest.clean.log" 0)"
      emit FY_UNKNOWN_CTA "$(vit_token FY_UNKNOWN_CTA "$WORK/vitest.clean.log" 0)"
      emit CANCEL_VITEST_EXIT "$VITEST_EXIT"
    fi
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      strip_ansi "$WORK/vitest.log" | tail -40 >&2
    fi
    ;;

  r4)
    DIST="frontend-mobile/dist-weapp"
    PAGE_WXML="$DIST/pages-weapp/face-verify/index.wxml"
    SRC="frontend-mobile/src/pages/FaceVerify.jsx"

    if [ ! -d "$REPO/frontend-mobile/node_modules" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules not found — run npm ci in frontend-mobile" >&2
      BUILD_EXIT=2
    else
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env
        heavy npm run build:weapp
      ) > "$WORK/build.log" 2>&1
      BUILD_EXIT=$?
      strip_ansi "$WORK/build.log" | tail -12
    fi
    emit BUILD_WEAPP_EXIT "$BUILD_EXIT"

    if [ ! -f "$PAGE_WXML" ]; then
      echo "MISSING_ARTIFACT: $PAGE_WXML" >&2
      emit WEAPP_WXML_RAW_HTML 1
      emit WEAPP_WXML_CTA 0
      emit WEAPP_WXML_BLOCKED 0
    else
      # 该页 wxml 不得含原生 HTML 交互/媒体标签（AGENTS.md 产物探针）。
      RAW_HTML="$(grep -cE '<(div|span|img|button|input|textarea|p|select|a)\b' "$PAGE_WXML" 2>/dev/null || true)"
      case "${RAW_HTML:-}" in ''|*[!0-9]*) RAW_HTML=0 ;; esac
      echo "# $PAGE_WXML raw-html lines=$RAW_HTML"
      echo "# $PAGE_WXML:"; cat "$PAGE_WXML"; echo
      emit WEAPP_WXML_RAW_HTML "$RAW_HTML"

      # Taro 把中文串转义为 \uXXXX，且静态节点落在共享 base.wxml / 模块 chunk：
      # 在整棵产物里按解码后的文本判定「用户可见文案确实进了 weapp 产物」。
      CTA_TEXT="$(grep -oE "t\('([^']*)'\)" "$SRC" | sed -E "s/^t\('//; s/'\)$//" | grep -Fx '改走人工通道' | head -1)"
      echo "# impl CTA text=$CTA_TEXT"
      CTA_HITS="$(python3 - "$DIST" "$CTA_TEXT" <<'PY'
import glob
import re
import sys

dist, cta = sys.argv[1], sys.argv[2]
decoded = []
for path in glob.glob(dist + '/**/*.js', recursive=True) + glob.glob(dist + '/**/*.wxml', recursive=True):
    try:
        raw = open(path, encoding='utf-8', errors='ignore').read()
    except OSError:
        continue
    decoded.append(re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m.group(1), 16)), raw))
blob = '\n'.join(decoded)
print('WEAPP_WXML_CTA=' + str(1 if cta and cta in blob else 0))
print('WEAPP_WXML_BLOCKED=' + str(1 if '微信提示该功能暂不可用' in blob else 0))
PY
)"
      printf '%s\n' "$CTA_HITS"
      emit WEAPP_WXML_CTA "$(printf '%s\n' "$CTA_HITS" | sed -nE 's/^WEAPP_WXML_CTA=([0-9]+)$/\1/p' | tail -1)"
      emit WEAPP_WXML_BLOCKED "$(printf '%s\n' "$CTA_HITS" | sed -nE 's/^WEAPP_WXML_BLOCKED=([0-9]+)$/\1/p' | tail -1)"
    fi
    ;;

  r5)
    UI_DOC="docs/spec/ui/ui.md"
    CASES_DOC="docs/cases/id-photos.md"
    SRC="frontend-mobile/src/pages/FaceVerify.jsx"

    # 默认口径：规格仍写「仅显示自动核身」（未被改成双通道常显）。
    AUTO_DEFAULT="$(grep -c '仅显示自动核身' "$UI_DOC" || true)"
    case "${AUTO_DEFAULT:-}" in ''|*[!0-9]*) AUTO_DEFAULT=0 ;; esac
    DOC_UI_AUTO_DEFAULT=0
    [ "$AUTO_DEFAULT" -ge 1 ] && DOC_UI_AUTO_DEFAULT=1

    # 兜底段：失败分流 + 人工通道 + 取消文案逐字保留，三者同时命中才算写入。
    FALLBACK_HITS=0
    for needle in '自动通道失败兜底（#3065）' '改走人工通道' '已取消核身'; do
      if grep -qF "$needle" "$UI_DOC"; then FALLBACK_HITS=$((FALLBACK_HITS + 1)); fi
    done
    DOC_UI_FALLBACK=0
    [ "$FALLBACK_HITS" -eq 3 ] && DOC_UI_FALLBACK=1
    echo "# $UI_DOC fallback markers: $FALLBACK_HITS/3"

    # 文案一致：实现里的按钮文案与平台限制提示必须逐字出现在规格中。
    T_TEXTS="$(grep -oE "t\('([^']*)'\)" "$SRC" | sed -E "s/^t\('//; s/'\)$//")"
    CTA_TEXT="$(printf '%s\n' "$T_TEXTS" | grep -Fx '改走人工通道' | head -1)"
    BLOCKED_TEXT="$(printf '%s\n' "$T_TEXTS" | grep -F '微信提示该功能暂不可用' | head -1)"
    DOC_UI_COPY=0
    if [ -n "$CTA_TEXT" ] && [ -n "$BLOCKED_TEXT" ] \
       && grep -qF "$CTA_TEXT" "$UI_DOC" && grep -qF "$BLOCKED_TEXT" "$UI_DOC"; then
      DOC_UI_COPY=1
    fi
    echo "# impl CTA=$CTA_TEXT"
    echo "# impl BLOCKED=$BLOCKED_TEXT"

    # 用例文档：自动核身流程补「失败分支」→ 人工通道 + 人工审核。
    CASES_HITS=0
    for needle in '失败分支' '改走人工通道' '人工审核'; do
      if grep -qF "$needle" "$CASES_DOC"; then CASES_HITS=$((CASES_HITS + 1)); fi
    done
    DOC_CASES_FALLBACK=0
    [ "$CASES_HITS" -ge 3 ] && DOC_CASES_FALLBACK=1
    echo "# $CASES_DOC failure-branch markers: $CASES_HITS/3"

    emit DOC_UI_AUTO_DEFAULT "$DOC_UI_AUTO_DEFAULT"
    emit DOC_UI_FALLBACK "$DOC_UI_FALLBACK"
    emit DOC_UI_COPY "$DOC_UI_COPY"
    emit DOC_CASES_FALLBACK "$DOC_CASES_FALLBACK"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
