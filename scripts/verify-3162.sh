#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3162.sh — evidence runner for #3162
#   第二证件类型 / 介绍信 / 推荐信退役
#
# 用法：bash scripts/verify-3162.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1  docs/evidence/3162/R1-upload-contract.txt
#       `POST /api/user/id-photo`：无类型/带类型/非法枚举/带介绍信一律 20000 且两列 NULL；
#       正反面前置仍 40902；历史值不被覆盖。
#   r2  docs/evidence/3162/R2-registration.txt
#       建会话/会话上传/注册完成：类型与介绍信都不落库，照片键仍写入。
#   r3  docs/evidence/3162/R3-review.txt
#       `kind=second_doc` approve 只置认证态；历史类型只读可查；无 40912；注册批次不变。
#   r4  docs/evidence/3162/R4-deposit-waiver.txt
#       免押资格去掉学生/教师维度，保留实名 + 第二证件已审核。
#   r5  docs/evidence/3162/R5-mobile-render.txt
#       三处入口真 `render(`：无类型控件/无介绍信控件/无类型文案；PUT 不带类型。
#   r6  docs/evidence/3162/R6-pc-dom.txt
#       esbuild + Chromium `--dump-dom`：审核弹窗只读历史类型、用户管理无类型筛选。
#   r7  docs/evidence/3162/R7-letter-retire.txt
#       下单不再要求/落库推荐信；担保人校验未放宽；前端残留代码/模板已删除。
#   r8  docs/evidence/3162/R8-docs-i18n.txt
#       六份文档新口径 + 词典旧键清除。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r8 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go test / vitest / node）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`）；不可达时 `go test` 直接非 0（禁 skip）。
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
      echo "usage: bash scripts/verify-3162.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3162.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3162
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
FIX_COMMIT_PIN="cbaee4de7be4e1975a0c3a3ee45565e7be5438c8"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3139/#3152/#3156 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  # 本机 /tmp 是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3139/#3152/#3156 同口径），否则重跑上一个模式会把下一个模式判成 dirty。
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

strip_ansi() { sed -E $'s/\x1b\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3162 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3162 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
MODE_FAIL=0
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  MODE_FAIL=1
  return 1
}

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -10
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-upload-contract.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3162 R1：POST /api/user/id-photo 不再要求类型/介绍信，正反面前置保留"

  local rc
  run_go_test "UPLOAD" '^TestSecondDocRetire3162Upload$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '^TestSecondDocRetire3162Upload\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local log="$WORK/r1.log.clean" v
  for spec in \
    UPLOAD_NO_TYPE_CODE:20000 \
    UPLOAD_NO_TYPE_DB_NULL:1 \
    UPLOAD_STUDENT_NO_LETTER_CODE:20000 \
    UPLOAD_NO_INTRO_REASON:0 \
    UPLOAD_BAD_TYPE_CODE:20000 \
    UPLOAD_LETTER_NOT_STORED:1 \
    UPLOAD_FRONT_BACK_MISSING:40902 \
    UPLOAD_FRONT_BACK_OK:1 \
    UPLOAD_HISTORY_TYPE_PRESERVED:1; do
    v="$(pick "${spec%%:*}" "$log")"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
  return $MODE_FAIL
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-registration.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3162 R2：注册会话/上传/完成都不写类型与介绍信"

  local rc1 rc2
  run_go_test "SESSION" '^TestSecondDocRetire3162RegistrationSession$' "$WORK/r2a.log"
  rc1=$?
  run_go_test "DONE" '^TestSecondDocRetire3162RegistrationDone$' "$WORK/r2b.log"
  rc2=$?
  info "go test ./handlers -run '^TestSecondDocRetire3162RegistrationSession\$' exit=$rc1"
  info "go test ./handlers -run '^TestSecondDocRetire3162RegistrationDone\$' exit=$rc2"
  [ "$rc1" = "0" ] && [ "$rc2" = "0" ] || MODE_FAIL=1

  cat "$WORK/r2a.log.clean" "$WORK/r2b.log.clean" > "$WORK/r2.log.clean"
  local log="$WORK/r2.log.clean" v
  for spec in \
    SESSION_CREATE_IGNORES_TYPE:20000 \
    SESSION_OTHER_NO_TYPE_CODE:20000 \
    SESSION_STUDENT_NO_LETTER_CODE:20000 \
    SESSION_FORM_TYPE_EMPTY:1 \
    SESSION_FORM_LETTER_EMPTY:1 \
    SESSION_INTRO_SIDE_CODE:20000 \
    SESSION_INTRO_NOT_PERSISTED:1 \
    REGISTER_DONE_TYPE_NULL:1 \
    REGISTER_DONE_LETTER_NULL:1; do
    v="$(pick "${spec%%:*}" "$log")"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
  return $MODE_FAIL
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-review.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3162 R3：second_doc approve 只置认证态，类型为历史只读"

  local rc
  run_go_test "REVIEW" '^TestSecondDocRetire3162Review$' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run '^TestSecondDocRetire3162Review\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local log="$WORK/r3.log.clean" v
  for spec in \
    REVIEW_APPROVE_NO_TYPE_CODE:20000 \
    REVIEW_VERIFIED_SET:1 \
    REVIEW_TYPE_STAYS_NULL:1 \
    REVIEW_LEGACY_TYPE_READ:1 \
    REVIEW_NO_40912:0 \
    REVIEW_REGISTRATION_UNCHANGED:1; do
    v="$(pick "${spec%%:*}" "$log")"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
  return $MODE_FAIL
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-deposit-waiver.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3162 R4：免押资格去掉学生/教师维度（保留实名 + 第二证件已审核）"

  local rc
  run_go_test "WAIVER" '^TestSecondDocRetire3162Waiver$' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run '^TestSecondDocRetire3162Waiver\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local log="$WORK/r4.log.clean" v
  for spec in \
    WAIVER_WORK_TYPE_ELIGIBLE:1 \
    WAIVER_NIL_TYPE_ELIGIBLE:1 \
    WAIVER_STUDENT_REASON_COUNT:0 \
    WAIVER_FACE_REQUIRED:1 \
    WAIVER_SECOND_DOC_REQUIRED:1 \
    WAIVER_ENDPOINT_CODE:20000 \
    WAIVER_MSG_NO_STUDENT_TEACHER:1; do
    v="$(pick "${spec%%:*}" "$log")"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
  return $MODE_FAIL
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-mobile-render.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3162 R5：三处入口真 render —— 无类型/介绍信控件，PUT 不带类型"

  local rc
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy npx vitest run scripts/page-smoke/second-doc-retired-3162.test.jsx
  ) > "$WORK/r5.log" 2>&1
  rc=$?
  strip_ansi "$WORK/r5.log" > "$WORK/r5.log.clean"
  grep -E 'Test Files|Tests |✓ scripts/page-smoke/second-doc-retired' "$WORK/r5.log.clean" \
    | sed 's/^/# VITEST /' | tee -a "$BODY" | tail -8
  info "npx vitest run scripts/page-smoke/second-doc-retired-3162.test.jsx exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local log="$WORK/r5.log.clean" v
  for spec in \
    UI_EDIT_TYPE_CONTROL:0 \
    UI_EDIT_INTRO_CONTROL:0 \
    UI_EDIT_TYPE_TEXT:0 \
    UI_EDIT_PUT_TYPE_FIELD:0 \
    UI_EDIT_FRONTBACK_HINT:1 \
    UI_REGISTER_TYPE_CONTROL:0 \
    UI_REGISTER_INTRO_CONTROL:0 \
    UI_PROFILE_TYPE_CONTROL:0 \
    UI_PROFILE_INTRO_CONTROL:0 \
    UI_RENDER_FATAL:0; do
    v="$(grep -oE "${spec%%:*}=[0-9]+" "$log" | tail -n 1 | cut -d= -f2)"
    [ -n "$v" ] || v="-1"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
  return $MODE_FAIL
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-pc-dom.txt"
  BODY="$WORK/r6.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3162 R6：PC 审核弹窗只读历史类型 / 用户管理无类型筛选（真实 DOM）"

  local rc
  heavy node "$REPO/scripts/verify-3162-pc.mjs" > "$WORK/r6.log" 2>&1
  rc=$?
  grep -E '^PC_[A-Z_]+=' "$WORK/r6.log" | sed 's/^/# DOM /' | tee -a "$BODY" | tail -8
  info "node scripts/verify-3162-pc.mjs exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local log="$WORK/r6.log" v
  for spec in \
    PC_REVIEW_TYPE_SELECT:0 \
    PC_REVIEW_HISTORY_TYPE_TEXT:1 \
    PC_REVIEW_PAYLOAD_TYPE_FIELD:0 \
    PC_REVIEW_INTRO_GATE:0 \
    PC_USERS_FILTER_OPTION:0 \
    PC_RENDER_FATAL:0; do
    v="$(grep -oE "^${spec%%:*}=[0-9]+" "$log" | tail -n 1 | cut -d= -f2)"
    [ -n "$v" ] || v="-1"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
  return $MODE_FAIL
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-letter-retire.txt"
  BODY="$WORK/r7.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3162 R7：推荐信退役（下单不再要求/落库；前端残留与模板删除）"

  local rc
  run_go_test "LETTER" '^TestSecondDocRetire3162Letter$' "$WORK/r7.log"
  rc=$?
  info "go test ./handlers -run '^TestSecondDocRetire3162Letter\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  # #3162 Round 1 Bug 1：同包邻居 `deposit_tiers_2321_test.go` 曾仍断言推荐信落库，
  # 与本单「推荐信不再落库」矛盾。该套件不在合同 token 内（合同冻结），但必须在
  # 本行执行并以 rc 判定，避免「实现改了、邻居断言没翻」再次逃过 gate。
  local tier_rc
  run_go_test "TIERS" '^TestDepositTiers_2321' "$WORK/r7-tiers.log"
  tier_rc=$?
  info "go test ./handlers -run '^TestDepositTiers_2321' exit=$tier_rc"
  [ "$tier_rc" = "0" ] || MODE_FAIL=1

  local log="$WORK/r7.log.clean" v
  for spec in \
    ORDER_REDUCED_NO_LETTER_CODE:20000 \
    ORDER_LETTER_NOT_STORED:1 \
    ORDER_LETTER_FIELD_IGNORED:20000 \
    ORDER_GUARANTORS_REQUIRED:40002; do
    v="$(pick "${spec%%:*}" "$log")"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done

  # 前端残留：组件/模板/导出/死 state（源码存在性 + 引用计数）。
  local comp_absent=0 pdf_absent=0 export_hits dead_state
  [ ! -e "frontend-mobile/src/components/IntroLetterUploader.jsx" ] && comp_absent=1
  [ ! -e "frontend-mobile/public/deposit-waiver-recommendation-template.pdf" ] && pdf_absent=1
  export_hits="$(grep -rEc 'downloadLetterTemplate|uploadLetterPhoto' frontend-mobile/src 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
  dead_state="$(grep -cE 'letterUrl|letterUploading|handleLetterUpload' frontend-mobile/src/pages-weapp/Checkout.jsx 2>/dev/null || true)"
  [ -n "$dead_state" ] || dead_state=0

  check FE_INTRO_COMPONENT_ABSENT 1 "$comp_absent" || true
  check FE_LETTER_EXPORT_HITS 0 "$export_hits" || true
  check FE_LETTER_DEAD_STATE 0 "$dead_state" || true
  check PDF_TEMPLATE_ABSENT 1 "$pdf_absent" || true
  emit FE_INTRO_COMPONENT_ABSENT "$comp_absent"
  emit FE_LETTER_EXPORT_HITS "$export_hits"
  emit FE_LETTER_DEAD_STATE "$dead_state"
  emit PDF_TEMPLATE_ABSENT "$pdf_absent"

  return $MODE_FAIL
}

row_r8() {
  ARTIFACT="$OUT_DIR/R8-docs-i18n.txt"
  BODY="$WORK/r8.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3162 R8：文档与词典口径同步（退役表述 0 处残留）"

  local docs="docs/spec/features.md docs/spec/api/api.md docs/spec/ui/ui.md docs/cases/id-photos.md docs/cases/user-management.md docs/topics/wechat/wechat-payscore-deposit-waiver.md"
  local v

  v="$(grep -c '第二证件不再区分类型（#3162）' docs/spec/features.md 2>/dev/null || true)"; [ -n "$v" ] || v=0
  [ "$v" -ge 1 ] && v=1
  check DOC_FEATURES_RETIRED 1 "$v" || true; emit DOC_FEATURES_RETIRED "$v"

  v="$(grep -c '#3162' docs/spec/api/api.md 2>/dev/null || true)"; [ -n "$v" ] || v=0
  [ "$v" -ge 1 ] && v=1
  check DOC_API_RETIRED 1 "$v" || true; emit DOC_API_RETIRED "$v"

  v="$(grep -c '第二证件区（#3162）' docs/spec/ui/ui.md 2>/dev/null || true)"; [ -n "$v" ] || v=0
  [ "$v" -ge 1 ] && v=1
  check DOC_UI_RETIRED 1 "$v" || true; emit DOC_UI_RETIRED "$v"

  v="$(grep -c '无证件类型选择、无介绍信' docs/cases/id-photos.md 2>/dev/null || true)"; [ -n "$v" ] || v=0
  [ "$v" -ge 1 ] && v=1
  check DOC_CASES_IDPHOTOS 1 "$v" || true; emit DOC_CASES_IDPHOTOS "$v"

  # 「类型未定」只允许以退役说明出现（`不再显示「类型未定」`）；当前口径 0 处。
  v="$(grep -c '不再显示「类型未定」' docs/cases/user-management.md 2>/dev/null || true)"; [ -n "$v" ] || v=0
  [ "$v" -ge 1 ] && v=1
  check DOC_CASES_USERMGMT 1 "$v" || true; emit DOC_CASES_USERMGMT "$v"

  # 旧判定行（`学生 / 教师 + 内部信用分`）必须已改写：命中 0 → 记 1。
  local pay_old
  pay_old="$(grep -c '学生 / 教师 + 内部信用分' docs/topics/wechat/wechat-payscore-deposit-waiver.md 2>/dev/null || true)"
  [ -n "$pay_old" ] || pay_old=0
  v=0; [ "$pay_old" = "0" ] && v=1
  check DOC_PAYSCORE_ROW 1 "$v" || true; emit DOC_PAYSCORE_ROW "$v"

  # 旧硬口径只能以「已退役（保留追溯）」形式出现：`#3162`/`已退役`/`~~`/`不再返回`
  # 等标记行不计入；任何把退役规则写成现行口径的行都算残留（#3162 Round 1 Bug 2）。
  local old_rule_re retired_re
  old_rule_re='`?second_doc_type`?[^|]{0,8}必填|未传介绍信|请选择第二证件类型|用户自报|审核员仍可修正|审核员可修正|第三证件类型为|介绍信仅在第二证件|学生证作为第二证件|需完成学生/教师身份认证|需要推荐信|需上传介绍信|40912'
  retired_re='#3162|已退役|已废止|不再返回|~~|已删除|不再要求|历史只读'
  v="$(grep -rnE "$old_rule_re" $docs 2>/dev/null | grep -vE "$retired_re" | wc -l | tr -d ' ')"
  [ -n "$v" ] || v=0
  check DOC_OLD_HARD_REQUIREMENT 0 "$v" || true; emit DOC_OLD_HARD_REQUIREMENT "$v"

  v="$(grep -c '学生证/教职工证/工作证等；类型由平台审核时指定' frontend-mobile/src/i18n/locales/zh-CN.json 2>/dev/null || true)"; [ -n "$v" ] || v=0
  check I18N_OBSOLETE_KEY 0 "$v" || true; emit I18N_OBSOLETE_KEY "$v"

  return $MODE_FAIL
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  ARTIFACT=""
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
    exit 1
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
  [ "$FINISH_RC" = "0" ] || exit "$FINISH_RC"
done

exit 0
