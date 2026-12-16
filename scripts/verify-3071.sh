#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3071.sh — evidence runner for #3071
#   实名认证绿色卡片四行未分行（weapp / H5 共用同一 .jsx）
#
# 用法：bash scripts/verify-3071.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3071/R1-render-lines.txt
#       jsdom 真实 `render(` + @testing-library，weapp/H5 双形态四行块级契约：
#       IDENTITY_CARD_LINES_WEAPP / IDENTITY_CARD_LINES_H5 / IDENTITY_MERGE_ABSENT /
#       IDENTITY_PRE_FIX_RED / IDENTITY_VITEST_EXIT
#   r2  docs/evidence/3071/R2-weapp-artifact.txt
#       weapp 构建产物探针（Node 22 + `npm run build:weapp`，内容锚点 + 前 200 字符窗口）：
#       WEAPP_BUILD_EXIT / PRODUCT_LINES_BLOCK / PRODUCT_OLD_FORM_ABSENT / NATIVE_HTML_TAGS
#   r3  docs/evidence/3071/R3-docs.txt
#       规格/用例口径静态断言：
#       DOCS_EXIT / UI_CARD_LINES_SPEC / CASES_BLOCK_RULE_PRESENT
#   r4  docs/evidence/3071/R4-editprofile-regression.txt
#       既有同页渲染用例回归（#2435 第二证件四态，本单不修改）：
#       EDITPROFILE_REGRESSION_FILES / EDITPROFILE_REGRESSION_EXIT / EDITPROFILE_REGRESSION_UNCHANGED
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
FIX_COMMIT_PIN="ce8c7be5135fbae344d98e35cb083a15048e8428"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3071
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
    TEST_FILE="scripts/page-smoke/identity-card-lines-3071.test.jsx"
    run_vitest "$TEST_FILE" "$WORK/vitest.log"
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(IDENTITY_)" "$WORK/vitest.clean.log" | tail -10

    emit IDENTITY_CARD_LINES_WEAPP "$(vit_token IDENTITY_CARD_LINES_WEAPP "$WORK/vitest.clean.log" 0)"
    emit IDENTITY_CARD_LINES_H5 "$(vit_token IDENTITY_CARD_LINES_H5 "$WORK/vitest.clean.log" 0)"
    emit IDENTITY_MERGE_ABSENT "$(vit_token IDENTITY_MERGE_ABSENT "$WORK/vitest.clean.log" 0)"
    emit IDENTITY_PRE_FIX_RED "$(vit_token IDENTITY_PRE_FIX_RED "$WORK/vitest.clean.log" 0)"
    emit IDENTITY_VITEST_EXIT "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      strip_ansi "$WORK/vitest.log" | tail -40 >&2
    fi
    ;;

  r2)
    DIST="frontend-mobile/dist-weapp"
    PAGE_JS="$DIST/pages-weapp/profile/edit/index.js"
    PAGE_WXML="$DIST/pages-weapp/profile/edit/index.wxml"

    if [ ! -d "$REPO/frontend-mobile/node_modules" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules not found — run npm ci in frontend-mobile" >&2
      BUILD_EXIT=2
    else
      rm -rf "$REPO/$DIST"
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env
        heavy npm run build:weapp
      ) > "$WORK/build.log" 2>&1
      BUILD_EXIT=$?
      strip_ansi "$WORK/build.log" | tail -12
    fi
    emit WEAPP_BUILD_EXIT "$BUILD_EXIT"

    if [ ! -f "$PAGE_JS" ]; then
      echo "MISSING_ARTIFACT: $PAGE_JS" >&2
      emit PRODUCT_LINES_BLOCK 0
      emit PRODUCT_OLD_FORM_ABSENT 0
      emit NATIVE_HTML_TAGS 0
    else
      # 该页 wxml 不得含原生 HTML 交互/媒体标签（AGENTS.md 产物探针）。
      if [ -f "$PAGE_WXML" ]; then
        RAW_HTML="$(grep -cE '<(div|span|img|button|input|textarea|p|select|a)\b' "$PAGE_WXML" 2>/dev/null || true)"
        case "${RAW_HTML:-}" in ''|*[!0-9]*) RAW_HTML=0 ;; esac
      else
        echo "MISSING_ARTIFACT: $PAGE_WXML" >&2
        RAW_HTML=0
      fi
      emit NATIVE_HTML_TAGS "$RAW_HTML"

      # 编译产物把中文转义为 \uXXXX；解码后按「内容锚点 + 前 200 字符窗口」断言，
      # 禁止整文件 grep（同文件警告态分支本就含 display:"block"，整文件 grep 恒真）。
      # 修前编译片段内嵌在 runner 里，用同一窗口函数复核（自证伪：期望 0）。
      PROBE_OUT="$(python3 - "$REPO/$PAGE_JS" <<'PY'
import re
import sys

# 四个内容锚点：绿卡四行的编译形态（第二个「✅ 已认证（类型由平台核定）」不匹配锚点）。
ANCHORS = [
    'children:"✅ 已认证"',
    'children:["姓名：",',
    'children:["身份证：",',
    'children:["认证时间：",',
]
WINDOW = 200  # 锚点前 200 字符窗口（样式对象紧邻 children）


def decode(raw):
    return re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m.group(1), 16)), raw)


def block_windows(blob):
    """每个锚点取前 WINDOW 字符窗口，窗口内含 display:"block" 计 1。"""
    hits = 0
    detail = []
    for anchor in ANCHORS:
        idx = blob.find(anchor)
        if idx < 0:
            detail.append(f'MISS:{anchor}')
            continue
        window = blob[max(0, idx - WINDOW):idx]
        ok = 'display:"block"' in window
        hits += 1 if ok else 0
        detail.append(f'{"BLOCK" if ok else "INLINE"}:{anchor}')
    return hits, detail


path = sys.argv[1]
blob = decode(open(path, encoding='utf-8', errors='ignore').read())
hits, detail = block_windows(blob)
for line in detail:
    print('ANCHOR_' + line, file=sys.stderr)
print('PRODUCT_LINES_BLOCK=' + str(hits))

# 修前编译片段（EditProfile.jsx 修复前四个 Text 的编译形态，逐字取自旧产物）。
PRE_FIX = (
    '(0,v.jsx)(u.EY,{style:{fontSize:13,color:"#16a34a",fontWeight:"600"},children:"✅ 已认证"}),'
    'xe&&(0,v.jsxs)(u.EY,{style:{fontSize:12,color:"#6b7280",marginTop:4},children:["姓名：",xe]}),'
    'ye&&(0,v.jsxs)(u.EY,{style:{fontSize:12,color:"#6b7280"},children:["身份证：",R(ye)]}),'
    'ze&&(0,v.jsxs)(u.EY,{style:{fontSize:12,color:"#9ca3af",marginTop:4},children:["认证时间：",(0,_.hC)(ze)]})'
)
old_hits, _ = block_windows(PRE_FIX)
print('PRODUCT_OLD_FORM_ABSENT=' + ('1' if old_hits == 0 else '0'))
PY
)" 2> "$WORK/probe.err"
      cat "$WORK/probe.err" >&2
      printf '%s\n' "$PROBE_OUT"

      emit PRODUCT_LINES_BLOCK "$(printf '%s\n' "$PROBE_OUT" | sed -nE 's/^PRODUCT_LINES_BLOCK=([0-9]+)$/\1/p' | tail -1)"
      emit PRODUCT_OLD_FORM_ABSENT "$(printf '%s\n' "$PROBE_OUT" | sed -nE 's/^PRODUCT_OLD_FORM_ABSENT=([0-9])$/\1/p' | tail -1)"
    fi
    ;;

  r3)
    UI_DOC="docs/spec/ui/ui.md"
    CASES_DOC="docs/cases/id-photos.md"

    # 规格新增「已认证卡片分行（#3071）」条款，且四要素齐全：
    #   逐行分列 / display:'block' / 禁连写 / 与 cases 条款同源。
    SPEC_HITS=0
    for needle in '已认证卡片分行（#3071）' "display:'block'" '禁止' 'docs/cases/id-photos.md'; do
      if grep -qF "$needle" "$UI_DOC"; then SPEC_HITS=$((SPEC_HITS + 1)); fi
    done
    # 条款必须真的提到「连写」反例（不是泛泛「禁止」）。
    if ! grep -qF '已认证姓名：' "$UI_DOC"; then SPEC_HITS=0; fi
    UI_CARD_LINES_SPEC=0
    [ "$SPEC_HITS" -ge 4 ] && UI_CARD_LINES_SPEC=1
    echo "# $UI_DOC clause markers: $SPEC_HITS/4"

    # 既有 cases「分行」条款不得被削弱（仍是「分行」+ display:'block'）。
    CASES_HITS=0
    for needle in '分行' "display:'block'"; do
      if grep -qF "$needle" "$CASES_DOC"; then CASES_HITS=$((CASES_HITS + 1)); fi
    done
    CASES_BLOCK_RULE_PRESENT=0
    [ "$CASES_HITS" -eq 2 ] && CASES_BLOCK_RULE_PRESENT=1
    echo "# $CASES_DOC block-rule markers: $CASES_HITS/2"

    DOCS_EXIT=0
    if [ "$UI_CARD_LINES_SPEC" -ne 1 ] || [ "$CASES_BLOCK_RULE_PRESENT" -ne 1 ]; then DOCS_EXIT=1; fi

    emit UI_CARD_LINES_SPEC "$UI_CARD_LINES_SPEC"
    emit CASES_BLOCK_RULE_PRESENT "$CASES_BLOCK_RULE_PRESENT"
    emit DOCS_EXIT "$DOCS_EXIT"
    ;;

  r4)
    REGRESSION_TEST="scripts/page-smoke/second-doc-type-fallback-2435.test.jsx"
    REGRESSION_FILE="frontend-mobile/$REGRESSION_TEST"

    if [ -f "$REPO/$REGRESSION_FILE" ]; then
      EDITPROFILE_REGRESSION_FILES=1
    else
      EDITPROFILE_REGRESSION_FILES=0
    fi

    run_vitest "$REGRESSION_TEST" "$WORK/vitest.log"
    EDITPROFILE_REGRESSION_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(R3_STATE_|R4_)" "$WORK/vitest.clean.log" | tail -12
    if [ "$EDITPROFILE_REGRESSION_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      strip_ansi "$WORK/vitest.log" | tail -40 >&2
    fi

    # 验收规则不得随实现一起改：该用例文件必须不在本单改动集里。
    BASE_REF="$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD)"
    CHANGED="$WORK/changed.txt"
    git diff --name-only "$BASE_REF"..HEAD > "$CHANGED" 2>/dev/null || true
    if grep -qxF "$REGRESSION_FILE" "$CHANGED"; then
      EDITPROFILE_REGRESSION_UNCHANGED=0
      echo "# WARN: $REGRESSION_FILE 出现在本单改动集中" >&2
    else
      EDITPROFILE_REGRESSION_UNCHANGED=1
    fi

    emit EDITPROFILE_REGRESSION_FILES "$EDITPROFILE_REGRESSION_FILES"
    emit EDITPROFILE_REGRESSION_EXIT "$EDITPROFILE_REGRESSION_EXIT"
    emit EDITPROFILE_REGRESSION_UNCHANGED "$EDITPROFILE_REGRESSION_UNCHANGED"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
