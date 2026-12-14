#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3160.sh — evidence runner for #3160
#   证件照上传失败原因透出 + 前置校验 + 删除确认/失败保护 + 核身页三态
#
# 用法：bash scripts/verify-3160.sh <r1|...|r11> [<row> ...]
#   r1  docs/evidence/3160/R1-upload-error.txt          立即上传 403/40902 → 展示服务端原文
#   r2  docs/evidence/3160/R2-defer-upload-error.txt    延迟上传（会话端点）同一语义 + 返回 null
#   r3  docs/evidence/3160/R3-second-doc-gate.txt       第二证件正反面前置（零请求 / 就绪后放行）
#   r4  docs/evidence/3160/R4-delete-confirm-cancel.txt 删除二次确认 + 取消零副作用
#   r5  docs/evidence/3160/R5-delete-failure.txt        删除失败不清空本地状态
#   r6  docs/evidence/3160/R6-delete-success-state.txt  删除成功清除失败态 → 保存不再被阻断
#   r7  docs/evidence/3160/R7-faceverify-weapp-error.txt weapp 取数失败三态 + 出口 + 无相机
#   r8  docs/evidence/3160/R8-faceverify-h5-error.txt    H5 取数失败 + 重试恢复采集入口
#   r9  docs/evidence/3160/R9-redgreen.txt               修前副本（通用串）vs 修后（服务端原文）
#   r10 docs/evidence/3160/R10-docs.txt                  文档口径同步（ui.md / cases）
#   r11 docs/evidence/3160/R11-eslint.txt                变更文件定向 ESLint no-undef=0
#   r12 docs/evidence/3160/R12-flip-3007.txt             既有用例 F1 翻转（#3007 定向回放，L3 码表文案）
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * `dirty` 只统计产品代码改动（排除本单 `docs/evidence/3160` 与 `tmp/`）——与
#     #3139/#3152/#3156 同口径：重新生成证据本身会重写已提交的 artifact。
#   * 每个模式只写自己的 artifact。兄弟行 artifact 未落盘时对账必然 FAIL（预期）：
#     生成证据时按 r1→r12 全量跑一遍，再跑一遍即可全绿。
#   * 重命令（vitest / eslint）经 ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `npm run build:weapp`（Decision Lock D9 / Gate-Board #2450）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-9]|r1[0-2]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3160.sh <r1..r12> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3160.sh <r1..r12> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3160
MOBILE_DIR="$REPO/frontend-mobile"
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
FIX_COMMIT_PIN="e9fa92f090f9ed791a29894bd232b484ddcc2593"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
PREFIX_COPY="$MOBILE_DIR/src/components/IdPhotoUploaderPrefix.jsx"
cleanup_work() {
  rm -rf "$WORK"
  rm -f "$PREFIX_COPY"
}
trap cleanup_work EXIT

BODY=""

# dirty 只统计产品代码（排除本单 evidence 与 tmp）——artifact 重生成不算 dirty。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(verify_lib_commit)" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# 从 vitest 输出里提取本行 token 的最终取值。
pick() { # <NAME> <logfile> [default]
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

MODE_FAIL=0
ARTIFACT=""
OVERALL_FAIL=0

# verify_rows "NAME=1 NAME2=0 ..." — 逐一比对并 emit（缺失/不符即 FAIL）。
verify_rows() {
  local spec="$1" pair name want got
  for pair in $spec; do
    name="${pair%%=*}"
    want="${pair#*=}"
    got="$(pick "$name" "$RAW" "-1")"
    if [ "$got" = "$want" ]; then
      info "OK $name=$got"
    else
      info "MISMATCH $name want=$want got=$got"
      MODE_FAIL=1
    fi
    emit "$name" "$got" || MODE_FAIL=1
  done
}

node22() {
  # shellcheck disable=SC1091
  if [ -f "$HOME/.nvm/nvm.sh" ]; then
    # shellcheck disable=SC1090
    . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 || true
    nvm use 22 >/dev/null 2>&1 || true
  fi
}

run_vitest() { # <config> <test-file> <test-name-filter> <token-regex>
  local config="$1" file="$2" filter="$3" pattern="$4" rc
  (
    cd "$MOBILE_DIR" || exit 2
    node22
    heavy ./node_modules/.bin/vitest run --config "$config" "$file" -t "$filter"
  ) > "$RAW" 2>&1
  rc=$?
  strip_ansi "$RAW" > "$RAW.clean"
  grep -oE "$pattern" "$RAW.clean" | sort -u
  if [ "$rc" != "0" ]; then
    info "VITEST_EXIT=$rc"
    grep -E 'FAIL|AssertionError|Error:|✕' "$RAW.clean" | tail -20 | sed 's/^/# vitest: /' >> "$BODY"
    MODE_FAIL=1
  else
    info "VITEST_EXIT=0"
  fi
}

row_begin() { # <artifact> <title>
  ARTIFACT="$OUT_DIR/$1"
  BODY="$WORK/$2.body"
  : > "$BODY"
  RAW="$WORK/$2.log"
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$3"
}

row_r1() {
  row_begin R1-upload-error.txt r1 "#3160 R1：立即上传 403+40902 必须展示服务端中文原文（非通用兜底）"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R1 immediate" '^(UPLOAD_[A-Z_]+=[0-9]+)$'
  verify_rows "UPLOAD_SERVER_MSG_PRESENT=1 UPLOAD_GENERIC_ONLY=0 UPLOAD_ASCII_LEAK=0 UPLOAD_ONCHANGE_CALLS=0"
}

row_r2() {
  row_begin R2-defer-upload-error.txt r2 "#3160 R2：延迟上传（会话端点）失败同一语义且 uploadPending() 返回 null"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R2 deferred" '^(DEFER_[A-Z_]+=[0-9]+)$'
  verify_rows "DEFER_SERVER_MSG_PRESENT=1 DEFER_GENERIC_ONLY=0 DEFER_RETURN_NULL=1"
}

row_r3() {
  row_begin R3-second-doc-gate.txt r3 "#3160 R3：第二证件正反面前置——缺失时零请求 + 中文提示；齐备时必须发请求"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R3 second document" '^(GATE_[A-Z_]+=[0-9]+)$'
  verify_rows "GATE_OTHER_REQUESTS=0 GATE_HINT_PRESENT=1 GATE_READY_REQUESTS=1"
}

row_r4() {
  row_begin R4-delete-confirm-cancel.txt r4 "#3160 R4：删除二次确认；取消 → 零 DELETE 请求且照片保留"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R4 delete confirmation" '^((CONFIRM_SHOWN|CANCEL_[A-Z_]+)=[0-9]+)$'
  verify_rows "CONFIRM_SHOWN=1 CANCEL_DELETE_REQUESTS=0 CANCEL_PHOTO_KEPT=1"
}

row_r5() {
  row_begin R5-delete-failure.txt r5 "#3160 R5：删除失败 → 照片保留、中文原因、onChange/onClear/上传态均不变"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R5 delete failure" '^(FAIL_DELETE_[A-Z_]+=[0-9]+)$'
  verify_rows "FAIL_DELETE_PHOTO_KEPT=1 FAIL_DELETE_MSG_ZH=1 FAIL_DELETE_STATE_UNCHANGED=1"
}

row_r6() {
  row_begin R6-delete-success-state.txt r6 "#3160 R6：删除成功清除该槽失败态 → 保存不再被误阻断"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R6 delete success" '^(OK_DELETE_[A-Z_]+=[0-9]+)$'
  verify_rows "OK_DELETE_REQUESTS=1 OK_DELETE_CLEARS_FAILURE=1 OK_DELETE_SAVE_NOT_BLOCKED=1"
}

row_r7() {
  row_begin R7-faceverify-weapp-error.txt r7 "#3160 R7：weapp 取数失败 → 重试态 + 两个出口、无相机、无假提示"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R7 face verify weapp" '^(WEAPP_[A-Z_]+=[0-9]+)$'
  verify_rows "WEAPP_FAIL_MSG_PRESENT=1 WEAPP_FAKE_HINT=0 WEAPP_RETRY_ENTRY=1 WEAPP_EXIT_CONTROLS=2 WEAPP_CAMERA_RENDERED=0 WEAPP_RENDER_FATAL=0"
}

row_r8() {
  row_begin R8-faceverify-h5-error.txt r8 "#3160 R8：H5 取数失败 → 不渲染采集入口；重试成功后恢复"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx \
    "R8 face verify h5" '^(H5_[A-Z_]+=[0-9]+)$'
  verify_rows "H5_FAIL_MSG_PRESENT=1 H5_FAKE_HINT=0 H5_RETRY_RECOVERS=1 H5_CAPTURE_RENDERED=0 H5_RENDER_FATAL=0"
}

row_r9() {
  row_begin R9-redgreen.txt r9 "#3160 R9：红绿对照——修前副本只出现通用串，修后源码含服务端原文"
  # 修前基线 = 本单**第一个** `fix(issue-3160)` 的父提交（与 scripts/verify-3093.sh 同口径）。
  # 取「最后一个 fix 提交的父提交」会让 fixreview 轮次把自己上一轮的修复当基线，
  # 红绿对照随之失效（PREFIX_GENERIC_ONLY 恒 0）；合同 R9 的 `<fix_commit>^`
  # 指的就是该单的 fix 提交，不是后续复审提交。
  local first_fix fix_sha
  FIX_FIRST_PIN="67cbebadf749514f66dabbcfe7abb11d847a524d"
  first_fix="${first_fix:-$FIX_FIRST_PIN}"
  fix_sha="$(git rev-parse "${first_fix:-$FIX_REF}")"
  if ! git show "${fix_sha}^:frontend-mobile/src/components/IdPhotoUploader.jsx" > "$PREFIX_COPY" 2>"$WORK/r9.prefix.log"; then
    info "PREFIX_COPY_FAILED: git show ${fix_sha}^:frontend-mobile/src/components/IdPhotoUploader.jsx"
    tail -3 "$WORK/r9.prefix.log" | sed 's/^/# prefix: /' >> "$BODY"
    MODE_FAIL=1
  else
    info "FIX_LINE_FIRST=${fix_sha}"
    info "PREFIX_COPY=$(git rev-parse --short=12 "${fix_sha}^"):frontend-mobile/src/components/IdPhotoUploader.jsx"
    run_vitest vitest.prefix3160.config.js scripts/page-smoke/id-photo-prefix-3160.spec.jsx \
      "R9 red-green" '^((PREFIX_[A-Z_]+|POSTFIX_[A-Z_]+|REDGREEN_[A-Z_]+)=[0-9]+)$'
    verify_rows "PREFIX_GENERIC_ONLY=1 PREFIX_SPEC_RAN=1 POSTFIX_SERVER_MSG=1 REDGREEN_DIFFERS=1"
  fi
  rm -f "$PREFIX_COPY"
}

row_r10() {
  row_begin R10-docs.txt r10 "#3160 R10：文档口径同步（ui.md §2.6.2/§2.25/§2.6.2a + cases/id-photos.md）"
  local ui="docs/spec/ui/ui.md"
  local cases="docs/cases/id-photos.md"

  local ui_confirm=0 ui_kernel=0 ui_upload=0 ui_gate=0 cases_upload=0 cases_delete=0

  if grep -Fq '删除后需重新上传并重新审核，确定删除该证件照？' "$ui"; then ui_confirm=1; fi
  if grep -Fq '加载失败，请重试' "$ui" && grep -Fq '状态加载失败（#3160）' "$ui"; then ui_kernel=1; fi
  if grep -Fq '先解析响应体' "$ui" && grep -Fq '禁止只显示通用' "$ui"; then ui_upload=1; fi
  if grep -Fq '阻止上传' "$ui" && grep -Fq '请先上传身份证正反面，再上传第二证件' "$ui"; then ui_gate=1; fi

  if grep -Fq '先解析响应体' "$cases" && grep -Fq 'ASCII 原始错误' "$cases"; then cases_upload=1; fi
  if grep -Fq '二次确认' "$cases" && grep -Fq '删除失败' "$cases" && grep -Fq '照片**不得消失**' "$cases"; then cases_delete=1; fi

  check_doc() { # <NAME> <got>
    local name="$1" got="$2"
    if [ "$got" = "1" ]; then info "OK $name=$got"; else info "MISMATCH $name want=1 got=$got"; MODE_FAIL=1; fi
    emit "$name" "$got" || MODE_FAIL=1
  }

  check_doc DOC_UI_PHOTO_DELETE_CONFIRM "$ui_confirm"
  check_doc DOC_UI_KERNEL_ERROR_STATE "$ui_kernel"
  check_doc DOC_UI_UPLOAD_ERROR_SOURCE "$ui_upload"
  check_doc DOC_UI_SECOND_DOC_GATE "$ui_gate"
  check_doc DOC_CASES_UPLOAD_ERROR_SOURCE "$cases_upload"
  check_doc DOC_CASES_DELETE_RULES "$cases_delete"
  info "UI_DOC=$ui CASES_DOC=$cases"
}

row_r11() {
  row_begin R11-eslint.txt r11 "#3160 R11：变更文件定向 ESLint（no-undef 归零，warning 不阻塞）"
  local files=(
    src/components/IdPhotoUploader.jsx
    src/services/api.js
    src/pages-weapp/profile/edit/EditProfile.jsx
    src/pages/FaceVerify.jsx
    scripts/page-smoke/id-photo-flow-3160.test.jsx
  )
  local rc
  (
    cd "$MOBILE_DIR" || exit 2
    node22
    heavy ./node_modules/.bin/eslint "${files[@]}" -f unix
  ) > "$WORK/r11.eslint.log" 2>&1
  rc=$?
  strip_ansi "$WORK/r11.eslint.log" > "$WORK/r11.eslint.clean"

  local no_undef
  no_undef="$(grep -c 'no-undef' "$WORK/r11.eslint.clean" || true)"
  no_undef="${no_undef:-0}"

  grep -E 'no-undef' "$WORK/r11.eslint.clean" | tail -10 | sed 's/^/# eslint: /' >> "$BODY" || true
  tail -5 "$WORK/r11.eslint.clean" | sed 's/^/# eslint: /' >> "$BODY" || true

  local want_exit=0
  if [ "$no_undef" = "0" ] && [ "$rc" = "0" ]; then want_exit=0; else MODE_FAIL=1; fi
  info "ESLINT_EXIT_RAW=$rc NO_UNDEF_COUNT=$no_undef"
  [ "$want_exit" = "0" ] || info "MISMATCH ESLINT_EXIT want=0 got=$rc"

  emit ESLINT_NO_UNDEF "$no_undef" || MODE_FAIL=1
  emit ESLINT_EXIT "$rc" || MODE_FAIL=1
}

row_r12() {
  row_begin R12-flip-3007.txt r12 "#3160 R12：既有断言翻转（#3007 F1）——50015+ASCII message 必须给码表文案，通用兜底串不得复现"
  run_vitest vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx \
    "never reports success on failure" '^((UPLOAD_MAPPED_MSG|UPLOAD_GENERIC_FALLBACK|ONCHANGE_ON_FAIL)=[0-9]+)$'
  verify_rows "UPLOAD_MAPPED_MSG=1 UPLOAD_GENERIC_FALLBACK=0 ONCHANGE_ON_FAIL=0"
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  "row_$row"
  if [ -z "$ARTIFACT" ]; then
    echo "ERROR: row $row produced no artifact" >&2
    exit 2
  fi

  if [ "$MODE_FAIL" = "1" ]; then
    {
      cat "$PROVENANCE"
      cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方 MISMATCH 行）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    OVERALL_FAIL=1
    continue
  fi

  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$ARTIFACT"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?

  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"
  [ "$FINISH_RC" = "0" ] || OVERALL_FAIL=1
done

exit "$OVERALL_FAIL"
