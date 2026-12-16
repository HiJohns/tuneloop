#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3553.sh — evidence runner for #3553
#   Clean up legacy #3162 documentation and stale copy
#
# 用法：bash scripts/verify-3553.sh <r1|...|r7> [<row> ...]
#   r1  docs/evidence/3553/R1-cases-doc.txt
#       小程序两阶段会员注册用例改为 #3162/#1924/#3006 现行口径；
#       旧词（学生证豁免/reg_student_exempt/证件类型 Picker/学生证即可/学生证）命中 0。
#   r2  docs/evidence/3553/R2-lease-doc.txt
#       押金差额档两处去掉推荐信，改为 #3161 现行资格；历史 internal 兼容说明保留。
#   r3  docs/evidence/3553/R3-faceverify-copy.txt
#       FaceVerify 无证件照状态条新文案（H5 + weapp 真实 render，vitest + @testing-library）。
#   r4  docs/evidence/3553/R4-legacy-residuals.txt
#       三处移动端死常量/死状态/旧注释清理 + PC 历史介绍信只读 label DOM render。
#   r5  docs/evidence/3553/R5-inventory-regression.txt
#       i18n inventory 重建/校验 + 既有 #3162 render 回归 + 改动文件 ESLint no-undef=0。
#   r6  docs/evidence/3553/R6-mobile-smoke.txt
#       frontend-mobile page-smoke 全量套件（npm run smoke）。
#   r7  docs/evidence/3553/R7-weapp-build.txt
#       weapp 构建通过 + dist-weapp wxml 原生 HTML 交互/媒体标签探针命中 0。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是 docs/evidence/3553/plan.md 的 ## Evidence Contract）。
#   * FIX_REF 可在 fix 提交后 pin 为不可变 commit（默认 HEAD）。
#   * 重命令（vitest / npm smoke / build:weapp / esbuild+Chromium / ESLint）经 heavy-run.sh
#     （host 锁只覆盖单条命令）。
#   * 每个模式只写自己的 artifact；兄弟行 artifact 未落盘时对账会暂时 FAIL，
#     首次生成后按 r1→r7 跑完（或重跑一次）即可全绿。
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
      echo "usage: bash scripts/verify-3553.sh <r1..r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3553.sh <r1..r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3553
MOBILE_DIR="$REPO/frontend-mobile"
PC_DIR="$REPO/frontend-pc"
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
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body"

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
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

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

has_all() { # <file> <literal>...
  local file="$1"; shift
  local p
  for p in "$@"; do
    if ! grep -Fq -- "$p" "$file" 2>/dev/null; then return 1; fi
  done
  return 0
}

# ---------------------------------------------------------------------------
row_r1() {
  local cases="docs/cases/cases.md"
  local sec="$WORK/r1-section.md"
  awk '
    /^### 场景：小程序两阶段会员注册/ { in_sec=1; print; next }
    in_sec && (/^### / || /^---/) { exit }
    in_sec { print }
  ' "$cases" > "$sec"
  local lines
  lines="$(wc -l < "$sec" | tr -d ' ')"
  local present=0 idreq=0 secopt=0 oldcli=0 noforce=0 batchnote=0 terms_absent=0
  if [ "${lines:-0}" -ge 8 ] && grep -Fq '身份证' "$sec"; then present=1; fi
  if has_all "$sec" '身份证正面/反面均必填并上传'; then idreq=1; fi
  if has_all "$sec" '第二证件照' '选填' '无类型选择' '无介绍信'; then secopt=1; fi
  if has_all "$sec" 'second_doc_type' 'intro_letter_url' '接受并忽略' '不落库'; then oldcli=1; fi
  if has_all "$sec" '可稍后完成实名认证' '不强制进入'; then noforce=1; fi
  # R1 second-doc batch note: kind=second_doc + id_photo_other_verified=true + face_verified isolation
  if has_all "$sec" 'kind=second_doc' 'id_photo_other_verified=true' '不影响 `face_verified`'; then batchnote=1; fi

  local old_re='学生证豁免|reg_student_exempt|证件类型 Picker|学生证即可|强制人脸识别引导|证件类型随表单|学生证'
  local old_hits
  old_hits="$(grep -cE "$old_re" "$sec" || true)"
  [ -n "$old_hits" ] || old_hits=0
  if [ "$old_hits" = "0" ]; then terms_absent=1; fi

  # Synthetic pre-#3162 fixture: detector must flag it (negative self-check).
  local neg="$WORK/r1-negative-old.md"
  printf '### 场景：小程序两阶段会员注册（#1663/#1845）\n- 学生证豁免\n- reg_student_exempt\n- 证件类型 Picker\n- 学生证即可\n' > "$neg"
  local neg_hits
  neg_hits="$(grep -cE "$old_re" "$neg" || true)"
  [ -n "$neg_hits" ] || neg_hits=0
  if [ "$neg_hits" = "0" ]; then terms_absent=0; fi

  info "R1 section lines=$lines old_term_hits=$old_hits synthetic_old_hits=$neg_hits"
  emit R1_SECTION_PRESENT "$present"
  emit R1_ID_PHOTO_REQUIRED "$idreq"
  emit R1_SECOND_DOC_OPTIONAL_NO_TYPE "$secopt"
  emit R1_OLD_CLIENT_FIELDS_IGNORED "$oldcli"
  emit R1_NO_FORCE_FACE_VERIFY "$noforce"
  emit R1_SECOND_DOC_BATCH_NOTE "$batchnote"
  emit R1_STUDENT_TERMS_ABSENT "$terms_absent"
  return 0
}

tier_line_ok() { # <line>
  local line="$1"
  [ -n "$line" ] || return 1
  printf '%s' "$line" | grep -Fq '实名' || return 1
  printf '%s' "$line" | grep -Fq '第二证件已审核' || return 1
  printf '%s' "$line" | grep -Fq '担保人' || return 1
  printf '%s' "$line" | grep -Fq '差额档资格' || return 1
  if printf '%s' "$line" | grep -Fq '推荐信'; then return 1; fi
  return 0
}

tier_recommend_absent() { # <line>
  local line="$1"
  [ -n "$line" ] || return 1
  if printf '%s' "$line" | grep -Fq '推荐信'; then return 1; fi
  return 0
}

row_r2() {
  local lease="docs/cases/lease.md"
  local l1 l2
  l1="$(grep -F '显式零差额档' "$lease" | grep -F 'deposit_reduced' | head -1)"
  l2="$(grep -F 'deposit_reduced=0' "$lease" | grep -F '已配置的零差额档' | head -1)"
  local ok1=0 ok2=0 absent=0 history=0
  if tier_line_ok "$l1"; then ok1=1; fi
  if tier_line_ok "$l2"; then ok2=1; fi
  if tier_recommend_absent "$l1" && tier_recommend_absent "$l2"; then absent=1; fi

  # Negative fixture: inject 推荐信 back into a zero-tier line; detector must reject.
  local neg="$WORK/r2-negative-tier.txt"
  printf '%s 推荐信\n' "$l2" > "$neg"
  local neg_line
  neg_line="$(cat "$neg")"
  if tier_recommend_absent "$neg_line"; then absent=0; fi

  if grep -Fq '不再要求' "$lease" && grep -Fq '仅保留给历史订单' "$lease"; then history=1; fi

  info "R2 tier_l336_len=${#l1} tier_l1075_len=${#l2} recommend_letter_absent=$absent history_note=$history"
  emit R2_ZERO_TIER_L336_OK "$ok1"
  emit R2_ZERO_TIER_L1075_OK "$ok2"
  emit R2_RECOMMEND_LETTER_ABSENT_IN_TIER "$absent"
  emit R2_HISTORY_NOTE_KEPT "$history"
  return 0
}

row_r3() {
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit R3_FACEVERIFY_H5_COPY_OK 0
    emit R3_FACEVERIFY_WEAPP_COPY_OK 0
    emit R3_FACEVERIFY_STUDENT_ABSENT 0
    emit R3_FACEVERIFY_RENDER_FATAL 999
    return 2
  fi
  local log="$WORK/r3-vitest.log" rc
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/legacy-copy-3553.test.jsx
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  local h5 weapp absent fatal
  h5="$(log_token R3_FACEVERIFY_H5_COPY_OK "$log.clean" 0)"
  weapp="$(log_token R3_FACEVERIFY_WEAPP_COPY_OK "$log.clean" 0)"
  absent="$(log_token R3_FACEVERIFY_STUDENT_ABSENT "$log.clean" 0)"
  fatal="$(log_token R3_FACEVERIFY_RENDER_FATAL "$log.clean" 999)"
  if [ "$rc" -ne 0 ]; then
    h5=0; weapp=0; absent=0
    [ "$fatal" = "0" ] && fatal=999
  fi
  info "R3 vitest_exit=$rc h5=$h5 weapp=$weapp absent=$absent fatal=$fatal"
  emit R3_FACEVERIFY_H5_COPY_OK "$h5"
  emit R3_FACEVERIFY_WEAPP_COPY_OK "$weapp"
  emit R3_FACEVERIFY_STUDENT_ABSENT "$absent"
  emit R3_FACEVERIFY_RENDER_FATAL "$fatal"
  return 0
}

row_r4() {
  local pc_profile="$REPO/frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx"
  local pc_edit="$REPO/frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx"
  local upl="$REPO/frontend-mobile/src/components/IdPhotoUploader.jsx"

  local n_profile n_edit n_upl
  n_profile="$(grep -cE 'ID_TYPE_OPTIONS|otherPicked|setOtherPicked|学生证' "$pc_profile" || true)"
  n_edit="$(grep -cE 'ID_TYPE_OPTIONS' "$pc_edit" || true)"
  n_upl="$(grep -cE '先选类型|student 必传介绍信|学生证豁免|otherPicked' "$upl" || true)"
  [ -n "$n_profile" ] || n_profile=0
  [ -n "$n_edit" ] || n_edit=0
  [ -n "$n_upl" ] || n_upl=0

  local left_absent=0 edit_absent=0 upl_absent=0
  [ "$n_profile" = "0" ] && left_absent=1
  [ "$n_edit" = "0" ] && edit_absent=1
  [ "$n_upl" = "0" ] && upl_absent=1

  local log="$WORK/r4-pc.log" rc
  (
    node22_env >/dev/null || exit 2
    heavy node scripts/verify-3553.mjs
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  local ro old_absent pc_fatal
  ro="$(log_token R4_PC_INTRO_READONLY_LABEL "$log.clean" 0)"
  old_absent="$(log_token R4_PC_INTRO_OLD_LABEL_ABSENT "$log.clean" 0)"
  pc_fatal="$(log_token R4_PC_RENDER_FATAL "$log.clean" 999)"
  if [ "$rc" -eq 2 ]; then
    echo "MISSING_INFRA: Chromium/PC DOM render unavailable" >&2
    left_absent=0; edit_absent=0; upl_absent=0
  elif [ "$rc" -ne 0 ]; then
    [ "$pc_fatal" = "0" ] && pc_fatal=999
  fi

  info "R4 profile_residual=$n_profile edit_residual=$n_edit uploader_residual=$n_upl pc_dom_exit=$rc"
  emit R4_PROFILE_COMPLETE_RESIDUAL_ABSENT "$left_absent"
  emit R4_EDIT_PROFILE_RESIDUAL_ABSENT "$edit_absent"
  emit R4_UPLOADER_COMMENT_RESIDUAL_ABSENT "$upl_absent"
  emit R4_PC_INTRO_READONLY_LABEL "$ro"
  emit R4_PC_INTRO_OLD_LABEL_ABSENT "$old_absent"
  emit R4_PC_RENDER_FATAL "$pc_fatal"
  [ "$rc" -eq 2 ] && return 2
  return 0
}

row_r5() {
  local build_log="$WORK/r5-build.log" build_rc
  (
    node22_env >/dev/null || exit 2
    heavy node scripts/i18n-inventory-build.mjs
  ) > "$build_log" 2>&1
  build_rc=$?

  local verify_log="$WORK/r5-verify.log" verify_rc
  (
    node22_env >/dev/null || exit 2
    heavy node scripts/i18n-inventory-verify.mjs --parity --check-md docs/ops/i18n-inventory.md --check-supplemental
  ) > "$verify_log" 2>&1
  verify_rc=$?
  strip_ansi "$verify_log" > "$verify_log.clean"

  local parity_diff supplemental_lost
  parity_diff="$(sed -nE 's/^PARITY:.*diff=([0-9]+).*/\1/p' "$verify_log.clean" | tail -1)"
  supplemental_lost="$(sed -nE 's/^SUPPLEMENTAL:.*lost=([0-9]+).*/\1/p' "$verify_log.clean" | tail -1)"
  [ -n "$parity_diff" ] || parity_diff=999
  [ -n "$supplemental_lost" ] || supplemental_lost=999

  local stale_n stale_absent
  stale_n="$(grep -cE '请先上传身份证或学生证照片|人脸识别前需先上传身份证件照（学生可上传学生证）。|介绍信（学生作为第二证件需上传）' docs/ops/i18n-inventory.csv || true)"
  [ -n "$stale_n" ] || stale_n=0
  stale_absent=0
  [ "$stale_n" = "0" ] && stale_absent=1

  local legacy_log="$WORK/r5-legacy.log" legacy_rc
  if ensure_frontend_deps; then
    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/second-doc-retired-3162.test.jsx
    ) > "$legacy_log" 2>&1
    legacy_rc=$?
  else
    legacy_rc=999
  fi

  local es_m=999 es_p=999 no_undef=999
  if ensure_frontend_deps; then
    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/eslint src/pages/FaceVerify.jsx src/pages-weapp/profile-complete/ProfileComplete.jsx src/pages-weapp/profile/edit/EditProfile.jsx src/components/IdPhotoUploader.jsx -f json
    ) > "$WORK/eslint-mobile.json" 2> "$WORK/eslint-mobile.err"
    es_m=$?
    (
      cd "$PC_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/eslint src/pages/System/UserManagement.jsx -f json
    ) > "$WORK/eslint-pc.json" 2> "$WORK/eslint-pc.err"
    es_p=$?
    no_undef="$(node -e '
      const fs = require("fs")
      let total = 0
      for (const f of process.argv.slice(1)) {
        let raw = ""
        try { raw = fs.readFileSync(f, "utf8") } catch (e) { process.stdout.write("999"); process.exit(0) }
        if (!raw.trim()) { process.stdout.write("999"); process.exit(0) }
        try {
          const arr = JSON.parse(raw)
          for (const x of arr) for (const m of (x.messages || [])) if (m.ruleId === "no-undef") total++
        } catch (e) { process.stdout.write("999"); process.exit(0) }
      }
      process.stdout.write(String(total))
    ' "$WORK/eslint-mobile.json" "$WORK/eslint-pc.json" 2>/dev/null)"
    [ -n "$no_undef" ] || no_undef=999
  fi
  local eslint_exit=1
  if [ "$es_m" = "0" ] && [ "$es_p" = "0" ]; then eslint_exit=0; fi

  info "R5 build_exit=$build_rc verify_exit=$verify_rc parity_diff=$parity_diff supplemental_lost=$supplemental_lost stale_hits=$stale_n legacy_exit=$legacy_rc eslint_mobile=$es_m eslint_pc=$es_p no_undef=$no_undef"
  emit R5_I18N_BUILD_EXIT "$build_rc"
  emit R5_I18N_VERIFY_EXIT "$verify_rc"
  emit R5_I18N_PARITY_DIFF "$parity_diff"
  emit R5_I18N_SUPPLEMENTAL_LOST "$supplemental_lost"
  emit R5_I18N_STALE_COPY_ABSENT "$stale_absent"
  emit R5_LEGACY_PAGE_TEST_EXIT "$legacy_rc"
  emit R5_ESLINT_EXIT "$eslint_exit"
  emit R5_ESLINT_NO_UNDEF "$no_undef"
  return 0
}

row_r6() {
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit R6_MOBILE_SMOKE_EXIT 999
    return 2
  fi
  local log="$WORK/r6-smoke.log" rc
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run smoke
  ) > "$log" 2>&1
  rc=$?
  info "R6 smoke_exit=$rc"
  emit R6_MOBILE_SMOKE_EXIT "$rc"
  return 0
}

row_r7() {
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit R7_WEAPP_BUILD_EXIT 999
    emit R7_WEAPP_NATIVE_HTML_TAGS 999
    return 2
  fi
  local log="$WORK/r7-weapp.log" rc
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:weapp
  ) > "$log" 2>&1
  rc=$?
  local hits=999
  if [ -d "$MOBILE_DIR/dist-weapp" ]; then
    hits="$(find "$MOBILE_DIR/dist-weapp" -type f -name '*.wxml' ! -name 'base.wxml' \
      -exec grep -lE '<(div|span|img|button|input|textarea|p|select|a)\b' {} + 2>/dev/null \
      | wc -l | tr -d ' ')"
    [ -n "$hits" ] || hits=0
  fi
  info "R7 weapp_build_exit=$rc native_html_tag_files=$hits"
  emit R7_WEAPP_BUILD_EXIT "$rc"
  emit R7_WEAPP_NATIVE_HTML_TAGS "$hits"
  return 0
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-cases-doc.txt" ;;
    r2) artifact="$OUT_DIR/R2-lease-doc.txt" ;;
    r3) artifact="$OUT_DIR/R3-faceverify-copy.txt" ;;
    r4) artifact="$OUT_DIR/R4-legacy-residuals.txt" ;;
    r5) artifact="$OUT_DIR/R5-inventory-regression.txt" ;;
    r6) artifact="$OUT_DIR/R6-mobile-smoke.txt" ;;
    r7) artifact="$OUT_DIR/R7-weapp-build.txt" ;;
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
    r7) row_r7 ;;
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
