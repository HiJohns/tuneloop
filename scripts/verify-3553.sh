#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3553.sh — evidence runner for #3553
#   #3162 旧口径遗留清理（文档 / FaceVerify 文案 / 轻量残留 / PC 历史介绍信只读）
#
# 用法：bash scripts/verify-3553.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#   r1  docs/evidence/3553/R1-cases-doc.txt
#       docs/cases/cases.md「小程序两阶段会员注册」小节现行口径 + 旧词 0 命中；
#       synthetic 旧文本负例夹具必须被检出。
#   r2  docs/evidence/3553/R2-lease-doc.txt
#       docs/cases/lease.md 两处零差额档资格去推荐信 + 历史说明保留；
#       synthetic 塞回「推荐信」负例夹具必须被检出。
#   r3  docs/evidence/3553/R3-faceverify-copy.txt
#       vitest 真实 render(H5 + weapp)：FaceVerify 无证件照状态条现行文案，无「学生证」。
#   r4  docs/evidence/3553/R4-legacy-residuals.txt
#       三个移动端源文件死常量/死状态/旧注释清理 + PC 历史介绍信只读 label
#       （esbuild + headless Chromium 真实 DOM render）。
#   r5  docs/evidence/3553/R5-inventory-regression.txt
#       i18n inventory 重建/校验（parity/supplemental）+ #3162 render 回归
#       + 5 个改动前端文件 ESLint JSON（no-undef=0）。
#   r6  docs/evidence/3553/R6-mobile-smoke.txt
#       frontend-mobile `npm run smoke` 全量 page-smoke（render）。
#   r7  docs/evidence/3553/R7-weapp-build.txt
#       frontend-mobile `npm run build:weapp` + dist-weapp wxml 原生 HTML 标签探针。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3553；dirty 排除 docs/evidence/3553 与 tmp），
#     末行 RESULT: PASS|FAIL（verify_lib_finish 对账；token 唯一源是计划 Evidence Contract）。
#   * 重命令（vitest / eslint / npm smoke / build:weapp / node PC render）经 heavy-run.sh
#     --scope host 单条持锁。
#   * 不跑全量 `go test ./...`（P20）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3553.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3553.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3553
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# #3553: verify_lib_dirty excludes docs/evidence/<issue> and tmp so reruns after
# the evidence commit stay clean and prior artifacts do not flip provenance.
verify_lib_dirty() {
  local repo out
  repo="$(verify_lib_repo_root)"
  out="$(git -C "$repo" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

# Node 22 (Taro v4 / project toolchain) — auto-detect nvm install.
NODE22_DIR="$(ls -d "$HOME"/.nvm/versions/node/v22.* 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$NODE22_DIR" ] && [ -x "$NODE22_DIR/bin/node" ]; then
  export PATH="$NODE22_DIR/bin:$PATH"
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""
MODE_FAIL=0

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_BAD:$entry" >&2
    MODE_FAIL=1
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

# check NAME WANT ACTUAL — 比对结论（不产生 token；失败写 # BAD 并置 MODE_FAIL）。
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  MODE_FAIL=1
  printf '# BAD %s expected=%s actual=%s\n' "$name" "$want" "$got" >> "$BODY"
  printf '# BAD %s expected=%s actual=%s\n' "$name" "$want" "$got" >&2
  return 1
}

# ---------------------------------------------------------------------------
# R1 detectors
# ---------------------------------------------------------------------------
r1_tokens() { # <file>
  local f="$1"
  local lines present idreq second oldclient noforce batch absent term
  lines="$(grep -cve '^[[:space:]]*$' "$f" 2>/dev/null || true)"
  [ -n "$lines" ] || lines=0
  present=0
  if [ "$lines" -gt 3 ] && grep -qF '身份证' "$f" && grep -qF 'second_doc' "$f"; then present=1; fi
  idreq=0
  if grep -qF '身份证正面/反面均必填并上传' "$f" && grep -qF 'front' "$f" && grep -qF 'back' "$f"; then idreq=1; fi
  second=0
  if grep -qF '第二证件照' "$f" && grep -qF '选填' "$f" && grep -qF '无类型选择' "$f" && grep -qF '无介绍信' "$f"; then second=1; fi
  oldclient=0
  if grep -qF 'second_doc_type' "$f" && grep -qF 'intro_letter_url' "$f" && grep -qF '接受并忽略' "$f" && grep -qF '不落库' "$f"; then oldclient=1; fi
  noforce=0
  if grep -qF '不强制进入' "$f" && grep -qF 'face-verify' "$f" && grep -qF '可稍后完成实名认证' "$f"; then noforce=1; fi
  batch=0
  if grep -qF 'kind=second_doc' "$f" && grep -qF 'status=pending' "$f" && grep -qF 'id_photo_other_verified=true' "$f" && grep -qF '不影响' "$f" && grep -qF 'face_verified' "$f"; then batch=1; fi
  absent=1
  for term in '学生证豁免' 'reg_student_exempt' '证件类型 Picker' '学生证即可' '强制人脸识别引导' '证件类型随表单' '学生证'; do
    if grep -qF -- "$term" "$f"; then absent=0; break; fi
  done
  printf 'R1_SECTION_PRESENT=%s\n' "$present"
  printf 'R1_ID_PHOTO_REQUIRED=%s\n' "$idreq"
  printf 'R1_SECOND_DOC_OPTIONAL_NO_TYPE=%s\n' "$second"
  printf 'R1_OLD_CLIENT_FIELDS_IGNORED=%s\n' "$oldclient"
  printf 'R1_NO_FORCE_FACE_VERIFY=%s\n' "$noforce"
  printf 'R1_SECOND_DOC_BATCH_NOTE=%s\n' "$batch"
  printf 'R1_STUDENT_TERMS_ABSENT=%s\n' "$absent"
}

extract_cases_section() { # <file> <out>
  awk '
    /^### 场景：小程序两阶段会员注册/ { in_s = 1; print; next }
    in_s && (/^### / || /^---/) { exit }
    in_s { print }
  ' "$1" > "$2"
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-cases-doc.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R1：docs/cases/cases.md 小程序两阶段会员注册小节现行口径"

  local src="$REPO/docs/cases/cases.md"
  local sec="$WORK/r1-section.md"
  extract_cases_section "$src" "$sec"

  r1_tokens "$sec" > "$WORK/r1.tokens"

  # synthetic 旧口径负例夹具：检测器必须检出旧词（absent 必须为 0）。
  local neg="$WORK/r1-negative.md"
  cat > "$neg" <<'EOF'
### 场景：小程序两阶段会员注册（#1663/#1845）
- 实名证件（#1845 口径）：**学生证豁免**——选择「学生证」类型并上传学生证照即可跳过身份证正反面
- 学生证豁免路径：提交前写标记 `reg_student_exempt`
- 证件类型 Picker = 学生证/教职工证/教师证/工作证/其他
- FaceVerify 页任一存在即放行采样（学生证即可）
- 支付完成强制人脸识别引导
- 姓名/昵称/手机/邮箱/地址/证件类型随表单
EOF
  local neg_absent
  neg_absent="$(r1_tokens "$neg" | sed -n 's/^R1_STUDENT_TERMS_ABSENT=//p')"
  info "negative fixture student-terms check=$neg_absent (want 0)"
  [ "$neg_absent" = "0" ] || MODE_FAIL=1

  local spec name want got
  for spec in \
    R1_SECTION_PRESENT:1 \
    R1_ID_PHOTO_REQUIRED:1 \
    R1_SECOND_DOC_OPTIONAL_NO_TYPE:1 \
    R1_OLD_CLIENT_FIELDS_IGNORED:1 \
    R1_NO_FORCE_FACE_VERIFY:1 \
    R1_SECOND_DOC_BATCH_NOTE:1 \
    R1_STUDENT_TERMS_ABSENT:1; do
    name="${spec%%:*}"
    want="${spec##*:}"
    got="$(sed -n "s/^${name}=//p" "$WORK/r1.tokens" | tail -1)"
    [ -n "$got" ] || got="-1"
    check "$name" "$want" "$got" || true
    emit "$name" "$got" || true
  done
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2 detectors
# ---------------------------------------------------------------------------
r2_tokens() { # <file>
  local f="$1"
  local tier1 tier2 l1 l2 absent hist
  tier1="$(grep -F 'deposit_reduced' "$f" 2>/dev/null | grep -F '显式零差额档' | head -1 || true)"
  tier2="$(grep -F 'deposit_reduced=0' "$f" 2>/dev/null | grep -F '零差额档' | head -1 || true)"
  l1=0
  if [ -n "$tier1" ] && printf '%s' "$tier1" | grep -qF '差额档资格' \
    && printf '%s' "$tier1" | grep -qF '实名' \
    && printf '%s' "$tier1" | grep -qF '第二证件已审核' \
    && printf '%s' "$tier1" | grep -qF '担保人' \
    && ! printf '%s' "$tier1" | grep -qF '推荐信'; then l1=1; fi
  l2=0
  if [ -n "$tier2" ] && printf '%s' "$tier2" | grep -qF '差额档资格' \
    && printf '%s' "$tier2" | grep -qF '实名' \
    && printf '%s' "$tier2" | grep -qF '第二证件已审核' \
    && printf '%s' "$tier2" | grep -qF '担保人' \
    && ! printf '%s' "$tier2" | grep -qF '推荐信'; then l2=1; fi
  absent=0
  if [ -n "$tier1" ] && [ -n "$tier2" ] \
    && ! printf '%s' "$tier1" | grep -qF '推荐信' \
    && ! printf '%s' "$tier2" | grep -qF '推荐信'; then absent=1; fi
  hist=0
  if grep -qF '不再要求' "$f" && grep -qF '仅保留给历史订单' "$f"; then hist=1; fi
  printf 'R2_ZERO_TIER_L336_OK=%s\n' "$l1"
  printf 'R2_ZERO_TIER_L1075_OK=%s\n' "$l2"
  printf 'R2_RECOMMEND_LETTER_ABSENT_IN_TIER=%s\n' "$absent"
  printf 'R2_HISTORY_NOTE_KEPT=%s\n' "$hist"
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-lease-doc.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R2：docs/cases/lease.md 零差额档资格去推荐信 + 历史说明保留"

  local src="$REPO/docs/cases/lease.md"
  r2_tokens "$src" > "$WORK/r2.tokens"

  local neg="$WORK/r2-negative.md"
  cat > "$neg" <<'EOF'
  - `instruments.deposit_reduced` 非空即已配置，`0` 为**显式零差额档**（差额档资格：实名 + 第二证件已审核 + ≥2 担保人 + 支付差额，推荐信）；
- 乐器未配置 `deposit_reduced`（或差额 ≥ 全额）→ 不提供差额选项（仅全额/零押金）；`deposit_reduced=0` 属于**已配置的零差额档**，仍要求差额档资格（实名 + 第二证件已审核 + ≥2 担保人 + 支付差额，#3161）。
- 新 payscore 信用路径**不再要求**「学生/教师身份 + 内部信用分 + 推荐信」；资格统一由**微信信用评测**承担。
- 旧 `internal` 资格路径**仅保留给历史订单与旧客户端兼容**。
EOF
  local neg_absent
  neg_absent="$(r2_tokens "$neg" | sed -n 's/^R2_RECOMMEND_LETTER_ABSENT_IN_TIER=//p')"
  info "negative fixture recommend-letter check=$neg_absent (want 0)"
  [ "$neg_absent" = "0" ] || MODE_FAIL=1

  local spec name want got
  for spec in \
    R2_ZERO_TIER_L336_OK:1 \
    R2_ZERO_TIER_L1075_OK:1 \
    R2_RECOMMEND_LETTER_ABSENT_IN_TIER:1 \
    R2_HISTORY_NOTE_KEPT:1; do
    name="${spec%%:*}"
    want="${spec##*:}"
    got="$(sed -n "s/^${name}=//p" "$WORK/r2.tokens" | tail -1)"
    [ -n "$got" ] || got="-1"
    check "$name" "$want" "$got" || true
    emit "$name" "$got" || true
  done
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-faceverify-copy.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R3：FaceVerify 无证件照状态条现行文案（H5 + weapp 真实 render）"

  local rc log="$WORK/r3.log"
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy npx vitest run scripts/page-smoke/legacy-copy-3553.test.jsx
  ) > "$log" 2>&1
  rc=$?
  info "vitest legacy-copy-3553 exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local spec name want got
  for spec in \
    R3_FACEVERIFY_H5_COPY_OK:1 \
    R3_FACEVERIFY_WEAPP_COPY_OK:1 \
    R3_FACEVERIFY_STUDENT_ABSENT:1 \
    R3_FACEVERIFY_RENDER_FATAL:0; do
    name="${spec%%:*}"
    want="${spec##*:}"
    got="$(grep -oE "${name}=[0-9]+" "$log" 2>/dev/null | tail -1 | cut -d= -f2 || true)"
    [ -n "$got" ] || got="-1"
    check "$name" "$want" "$got" || true
    emit "$name" "$got" || true
  done
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-legacy-residuals.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R4：轻量残留清理 + PC 历史介绍信只读 label（真实 DOM render）"

  local pc_file="$REPO/frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx"
  local ep_file="$REPO/frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx"
  local up_file="$REPO/frontend-mobile/src/components/IdPhotoUploader.jsx"

  local pc_hits ep_hits up_hits pc_absent ep_absent up_absent
  pc_hits="$(grep -cE 'ID_TYPE_OPTIONS|otherPicked|setOtherPicked|学生证' "$pc_file" 2>/dev/null || true)"
  ep_hits="$(grep -cE 'ID_TYPE_OPTIONS' "$ep_file" 2>/dev/null || true)"
  up_hits="$(grep -cE '先选类型|student 必传介绍信|学生证豁免|otherPicked' "$up_file" 2>/dev/null || true)"
  [ -n "$pc_hits" ] || pc_hits=999
  [ -n "$ep_hits" ] || ep_hits=999
  [ -n "$up_hits" ] || up_hits=999
  [ "$pc_hits" = "0" ] && pc_absent=1 || pc_absent=0
  [ "$ep_hits" = "0" ] && ep_absent=1 || ep_absent=0
  [ "$up_hits" = "0" ] && up_absent=1 || up_absent=0
  info "static residual hits: ProfileComplete=$pc_hits EditProfile=$ep_hits IdPhotoUploader=$up_hits"

  local rc log="$WORK/r4-pc.log"
  heavy node "$REPO/scripts/verify-3553.mjs" > "$log" 2>&1
  rc=$?
  info "PC DOM render exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local spec name want got
  for spec in R4_PC_INTRO_READONLY_LABEL:1 R4_PC_INTRO_OLD_LABEL_ABSENT:1 R4_PC_RENDER_FATAL:0; do
    name="${spec%%:*}"
    want="${spec##*:}"
    got="$(grep -oE "^${name}=[0-9]+" "$log" 2>/dev/null | tail -1 | cut -d= -f2 || true)"
    [ -n "$got" ] || got="-1"
    local var
    case "$name" in
      R4_PC_INTRO_READONLY_LABEL) var="$got" ;;
      R4_PC_INTRO_OLD_LABEL_ABSENT) var="$got" ;;
      R4_PC_RENDER_FATAL) var="$got" ;;
    esac
    check "$name" "$want" "$var" || true
  done

  local pc_label pc_old pc_fatal
  pc_label="$(grep -oE '^R4_PC_INTRO_READONLY_LABEL=[0-9]+' "$log" 2>/dev/null | tail -1 | cut -d= -f2 || true)"
  pc_old="$(grep -oE '^R4_PC_INTRO_OLD_LABEL_ABSENT=[0-9]+' "$log" 2>/dev/null | tail -1 | cut -d= -f2 || true)"
  pc_fatal="$(grep -oE '^R4_PC_RENDER_FATAL=[0-9]+' "$log" 2>/dev/null | tail -1 | cut -d= -f2 || true)"
  [ -n "$pc_label" ] || pc_label="-1"
  [ -n "$pc_old" ] || pc_old="-1"
  [ -n "$pc_fatal" ] || pc_fatal="-1"

  check R4_PROFILE_COMPLETE_RESIDUAL_ABSENT 1 "$pc_absent" || true
  check R4_EDIT_PROFILE_RESIDUAL_ABSENT 1 "$ep_absent" || true
  check R4_UPLOADER_COMMENT_RESIDUAL_ABSENT 1 "$up_absent" || true

  emit R4_PROFILE_COMPLETE_RESIDUAL_ABSENT "$pc_absent" || true
  emit R4_EDIT_PROFILE_RESIDUAL_ABSENT "$ep_absent" || true
  emit R4_UPLOADER_COMMENT_RESIDUAL_ABSENT "$up_absent" || true
  emit R4_PC_INTRO_READONLY_LABEL "$pc_label" || true
  emit R4_PC_INTRO_OLD_LABEL_ABSENT "$pc_old" || true
  emit R4_PC_RENDER_FATAL "$pc_fatal" || true
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
count_no_undef() { # <json-file> [...]
  node -e '
const fs = require("fs");
let n = 0;
for (const f of process.argv.slice(1)) {
  try {
    const data = JSON.parse(fs.readFileSync(f, "utf8"));
    for (const r of data) for (const m of (r.messages || [])) if (m.ruleId === "no-undef") n += 1;
  } catch (e) {
    console.log(999);
    process.exit(0);
  }
}
console.log(n);
' "$@"
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-inventory-regression.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R5：i18n inventory 重建/校验 + #3162 render 回归 + 改动文件 ESLint JSON"

  local build_rc verify_rc legacy_rc eslint_rc
  heavy node "$REPO/scripts/i18n-inventory-build.mjs" > "$WORK/r5-build.log" 2>&1
  build_rc=$?
  info "inventory build exit=$build_rc"
  [ "$build_rc" = "0" ] || MODE_FAIL=1

  heavy node "$REPO/scripts/i18n-inventory-verify.mjs" \
    --parity --check-md docs/ops/i18n-inventory.md --check-supplemental > "$WORK/r5-verify.log" 2>&1
  verify_rc=$?
  info "inventory verify exit=$verify_rc"
  [ "$verify_rc" = "0" ] || MODE_FAIL=1

  local parity_diff supp_lost
  parity_diff="$(sed -n 's/^PARITY:.*diff=\([0-9][0-9]*\).*/\1/p' "$WORK/r5-verify.log" | tail -1)"
  supp_lost="$(sed -n 's/^SUPPLEMENTAL:.*lost=\([0-9][0-9]*\).*/\1/p' "$WORK/r5-verify.log" | tail -1)"
  [ -n "$parity_diff" ] || parity_diff="-1"
  [ -n "$supp_lost" ] || supp_lost="-1"

  local stale=1 term
  for term in '请先上传身份证或学生证照片' '人脸识别前需先上传身份证件照（学生可上传学生证）' '介绍信（学生作为第二证件需上传）'; do
    if grep -qF -- "$term" "$REPO/docs/ops/i18n-inventory.csv"; then stale=0; break; fi
  done
  local new_copy_hits
  new_copy_hits="$(grep -cF '请先上传身份证正反面照片' "$REPO/docs/ops/i18n-inventory.csv" 2>/dev/null || true)"
  [ -n "$new_copy_hits" ] || new_copy_hits=0
  info "inventory new FaceVerify copy rows=$new_copy_hits"

  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy npx vitest run scripts/page-smoke/second-doc-retired-3162.test.jsx
  ) > "$WORK/r5-legacy.log" 2>&1
  legacy_rc=$?
  info "vitest second-doc-retired-3162 exit=$legacy_rc"
  [ "$legacy_rc" = "0" ] || MODE_FAIL=1

  local mobile_rc pc_rc
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy npx eslint --format json \
      src/pages/FaceVerify.jsx \
      src/pages-weapp/profile-complete/ProfileComplete.jsx \
      src/pages-weapp/profile/edit/EditProfile.jsx \
      src/components/IdPhotoUploader.jsx
  ) > "$WORK/r5-eslint-mobile.json" 2> "$WORK/r5-eslint-mobile.err"
  mobile_rc=$?
  (
    cd "$REPO/frontend-pc" || exit 2
    heavy npx eslint --format json src/pages/System/UserManagement.jsx
  ) > "$WORK/r5-eslint-pc.json" 2> "$WORK/r5-eslint-pc.err"
  pc_rc=$?
  eslint_rc="$mobile_rc"
  if [ "$mobile_rc" = "0" ] && [ "$pc_rc" != "0" ]; then eslint_rc="$pc_rc"; fi
  info "eslint exit: mobile=$mobile_rc pc=$pc_rc aggregate=$eslint_rc"
  [ "$eslint_rc" = "0" ] || MODE_FAIL=1

  local no_undef
  no_undef="$(count_no_undef "$WORK/r5-eslint-mobile.json" "$WORK/r5-eslint-pc.json")"
  [ -n "$no_undef" ] || no_undef=999

  local spec name want got
  for spec in \
    R5_I18N_BUILD_EXIT:0 \
    R5_I18N_VERIFY_EXIT:0 \
    R5_I18N_PARITY_DIFF:0 \
    R5_I18N_SUPPLEMENTAL_LOST:0 \
    R5_I18N_STALE_COPY_ABSENT:1 \
    R5_LEGACY_PAGE_TEST_EXIT:0 \
    R5_ESLINT_EXIT:0 \
    R5_ESLINT_NO_UNDEF:0; do
    name="${spec%%:*}"
    want="${spec##*:}"
    case "$name" in
      R5_I18N_BUILD_EXIT) got="$build_rc" ;;
      R5_I18N_VERIFY_EXIT) got="$verify_rc" ;;
      R5_I18N_PARITY_DIFF) got="$parity_diff" ;;
      R5_I18N_SUPPLEMENTAL_LOST) got="$supp_lost" ;;
      R5_I18N_STALE_COPY_ABSENT) got="$stale" ;;
      R5_LEGACY_PAGE_TEST_EXIT) got="$legacy_rc" ;;
      R5_ESLINT_EXIT) got="$eslint_rc" ;;
      R5_ESLINT_NO_UNDEF) got="$no_undef" ;;
    esac
    check "$name" "$want" "$got" || true
    emit "$name" "$got" || true
  done
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
row_r6() {
  ARTIFACT="$OUT_DIR/R6-mobile-smoke.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R6：frontend-mobile npm run smoke 全量 page-smoke"

  local rc
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy npm run smoke
  ) > "$WORK/r6.log" 2>&1
  rc=$?
  info "npm run smoke exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  check R6_MOBILE_SMOKE_EXIT 0 "$rc" || true
  emit R6_MOBILE_SMOKE_EXIT "$rc" || true
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
row_r7() {
  ARTIFACT="$OUT_DIR/R7-weapp-build.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  MODE_FAIL=0
  info "#3553 R7：frontend-mobile npm run build:weapp + wxml 原生 HTML 标签探针"

  local rc
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy npm run build:weapp
  ) > "$WORK/r7.log" 2>&1
  rc=$?
  info "npm run build:weapp exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local tags=999
  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null || true; } \
      | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
    [ -n "$tags" ] || tags=999
  fi
  info "wxml native-html probe files=$tags"

  check R7_WEAPP_BUILD_EXIT 0 "$rc" || true
  check R7_WEAPP_NATIVE_HTML_TAGS 0 "$tags" || true
  emit R7_WEAPP_BUILD_EXIT "$rc" || true
  emit R7_WEAPP_NATIVE_HTML_TAGS "$tags" || true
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
    echo "ERROR: $row assertions did not pass" >&2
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
