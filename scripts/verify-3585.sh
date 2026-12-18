#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3585.sh — evidence runner for #3585
#   担保人身份证正/反面上传误写顾客本人证件（PATCH: 三槽统一走 POST /api/upload）
#
# 用法：bash scripts/verify-3585.sh <r1|r2|r3|r4> [<row> ...]
#   r1  docs/evidence/3585/R1-h5-guarantor-upload.txt
#       vitest jsdom 真实 render/fireEvent：H5 担保人正/反/合同三槽上传/删除/OCR/保存。
#   r2  docs/evidence/3585/R2-weapp-guarantor-upload.txt
#       vitest jsdom 真实 render/fireEvent：weapp 分支同口径。
#   r3  docs/evidence/3585/R3-docs-source-guard.txt
#       三份文档口径 + 双端源码静态守护 + 负例检测器。
#   r4  docs/evidence/3585/R4-regression-build.txt
#       Node 22 ESLint(no-undef=0) + 5 个定向 vitest + fresh build:h5/build:weapp
#       + weapp wxml 原生 HTML 探针。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是 docs/evidence/3585/plan.md 合同）。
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
      echo "usage: bash scripts/verify-3585.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3585.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3585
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

# #3434: fix commit 是不可变 pin，禁止由历史反推（值取自 docs/evidence/3585/ provenance）。
FIX_COMMIT_PIN="c0e8c5fa4b4989719c55c4f93d12f3d52072f91e"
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

row_render() { # <row> <prefix> <test-file>
  local row="$1" prefix="$2" test_file="$3"
  local log="$WORK/$row-vitest.log" rc failed=0 token
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$test_file"
  ) > "$log" 2>&1
  rc=$?
  info "$row vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E "^${prefix}_[A-Z0-9_]+=[0-9-]+$" || true
  if [ "$rc" != "0" ]; then
    info "$row failure tail:"
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 40 | sed 's/^/# /' || true
  fi

  local tokens expected i
  if [ "$prefix" = "R1" ]; then
    tokens=(R1_RENDER R1_FRONT_UPLOAD_TO_API_UPLOAD R1_BACK_UPLOAD_TO_API_UPLOAD \
      R1_CONTRACT_UPLOAD_TO_API_UPLOAD R1_USER_ID_PHOTO_HITS R1_NO_DELETE_USER_ID_PHOTO \
      R1_OCR_FRONT_KEY R1_SAVE_BODY_PHOTOS R1_OK)
    expected=(1 1 1 1 0 1 1 1 1)
  else
    tokens=(R2_RENDER R2_FRONT_UPLOAD_TO_API_UPLOAD R2_BACK_UPLOAD_TO_API_UPLOAD \
      R2_CONTRACT_UPLOAD_TO_API_UPLOAD R2_USER_ID_PHOTO_HITS R2_NO_DELETE_USER_ID_PHOTO \
      R2_OCR_FRONT_KEY R2_SAVE_BODY_PHOTOS R2_OK)
    expected=(1 1 1 1 0 1 1 1 1)
  fi
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    emit "$token" "$(tok "$log" "$token")"
    expect "$token" "$(tok "$log" "$token")" "${expected[$i]}" || failed=1
  done
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

row_r1() {
  row_render r1 R1 scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx
}

row_r2() {
  row_render r2 R2 scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx
}

# --- R3 static guards -------------------------------------------------------
UI_DOC="docs/spec/ui/ui.md"
FEATURES_DOC="docs/spec/features.md"
CASES_DOC="docs/cases/lease.md"
H5_CHECKOUT="$MOBILE_DIR/src/pages/Checkout.jsx"
WEAPP_CHECKOUT="$MOBILE_DIR/src/pages-weapp/Checkout.jsx"

ui_doc_ok() { # <file>
  grep -Fq '担保人三槽（身份证正面/反面/担保合同）均经 `POST /api/upload`' "$1" \
    && grep -Fq '不得调用 `POST /api/user/id-photo` 或 `DELETE /api/user/id-photo`' "$1" \
    && grep -Fq '不写入/不重置顾客本人身份证/第二证件与实名审核状态' "$1"
}

ui_doc_no_user_endpoint_ok() { # <file>
  grep -Fq '不得调用 `POST /api/user/id-photo` 或 `DELETE /api/user/id-photo`' "$1" \
    && grep -Fq '删除仅清本地状态' "$1"
}

features_doc_ok() { # <file>
  grep -Fq '担保人身份证正/反面与担保合同照片均走通用上传 `POST /api/upload`' "$1" \
    && grep -Fq '不调用 `POST /api/user/id-photo` / `DELETE /api/user/id-photo`' "$1" \
    && grep -Fq '不写入/不重置顾客本人身份证与实名审核状态' "$1"
}

cases_doc_ok() { # <file>
  grep -Fq '担保人三张照片（身份证正反面及担保合同）均走通用上传接口 `POST /api/upload`' "$1" \
    && grep -Fq '不调用 `POST /api/user/id-photo` / `DELETE /api/user/id-photo`' "$1" \
    && grep -Fq '不写入/不失效顾客本人证件与实名状态' "$1"
}

src_slots_ok() { # <file>
  grep -Fq '<IdPhotoUploader side="front" uploadPath="/upload" onChange={onFrontPhotoChange} />' "$1" \
    && grep -Fq '<IdPhotoUploader side="back" uploadPath="/upload" onChange={setGPhotoBack} />' "$1" \
    && grep -Fq '<IdPhotoUploader side="other" uploadPath="/upload" label={t("担保合同")} onChange={setGPhotoOther} />' "$1"
}

row_r3() {
  local ui_all=0 ui_no_user=0 features_all=0 cases_all=0
  local h5_slots=0 weapp_slots=0 neg=0 ok=0

  if ui_doc_ok "$UI_DOC"; then ui_all=1; fi
  if ui_doc_no_user_endpoint_ok "$UI_DOC"; then ui_no_user=1; fi
  if features_doc_ok "$FEATURES_DOC"; then features_all=1; fi
  if cases_doc_ok "$CASES_DOC"; then cases_all=1; fi
  if src_slots_ok "$H5_CHECKOUT"; then h5_slots=1; fi
  if src_slots_ok "$WEAPP_CHECKOUT"; then weapp_slots=1; fi

  # Negative 1: strip the UI doc key sentence -> detector must reject.
  grep -v '担保人三槽（身份证正面/反面/担保合同）均经' "$UI_DOC" > "$WORK/neg-ui-3585.md" 2>/dev/null || true
  local neg_doc_ok=0
  if ui_doc_ok "$WORK/neg-ui-3585.md"; then neg_doc_ok=1; fi

  # Negative 2: drop one uploadPath from a copy of H5 Checkout -> detector must reject.
  sed 's/<IdPhotoUploader side="front" uploadPath="\/upload"/<IdPhotoUploader side="front"/' \
    "$H5_CHECKOUT" > "$WORK/neg-checkout-h5-3585.jsx" 2>/dev/null || true
  local neg_src_ok=0
  if src_slots_ok "$WORK/neg-checkout-h5-3585.jsx"; then neg_src_ok=1; fi

  if [ "$neg_doc_ok" = "0" ] && [ "$neg_src_ok" = "0" ]; then neg=1; fi

  if [ "$ui_all" = "1" ] && [ "$ui_no_user" = "1" ] && [ "$features_all" = "1" ] \
    && [ "$cases_all" = "1" ] && [ "$h5_slots" = "1" ] && [ "$weapp_slots" = "1" ] \
    && [ "$neg" = "1" ]; then
    ok=1
  fi

  emit R3_UI_DOC_ALL_SLOTS_UPLOAD "$ui_all"
  emit R3_UI_DOC_NO_USER_ID_PHOTO "$ui_no_user"
  emit R3_FEATURES_DOC_ALL_SLOTS_UPLOAD "$features_all"
  emit R3_CASES_DOC_ALL_SLOTS_UPLOAD "$cases_all"
  emit R3_SRC_CHECKOUT_H5_GUARANTOR_SLOTS "$h5_slots"
  emit R3_SRC_CHECKOUT_WEAPP_GUARANTOR_SLOTS "$weapp_slots"
  emit R3_NEG_DETECTOR "$neg"
  emit R3_OK "$ok"

  local failed=0
  expect R3_UI_DOC_ALL_SLOTS_UPLOAD "$ui_all" 1 || failed=1
  expect R3_UI_DOC_NO_USER_ID_PHOTO "$ui_no_user" 1 || failed=1
  expect R3_FEATURES_DOC_ALL_SLOTS_UPLOAD "$features_all" 1 || failed=1
  expect R3_CASES_DOC_ALL_SLOTS_UPLOAD "$cases_all" 1 || failed=1
  expect R3_SRC_CHECKOUT_H5_GUARANTOR_SLOTS "$h5_slots" 1 || failed=1
  expect R3_SRC_CHECKOUT_WEAPP_GUARANTOR_SLOTS "$weapp_slots" 1 || failed=1
  expect R3_NEG_DETECTOR "$neg" 1 || failed=1
  expect R3_OK "$ok" 1 || failed=1
  return "$failed"
}

row_r4() {
  local failed=0
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi

  # 1) ESLint on changed source files (no-undef=0)
  local eslint_json="$WORK/eslint.json" eslint_rc=0 eslint_undef='-'
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/eslint src/pages/Checkout.jsx src/pages-weapp/Checkout.jsx -f json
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

  # 2) targeted vitest regression (2 new + 3 existing)
  local vitest_log="$WORK/r4-vitest.log" vitest_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/guarantor-id-upload-h5-3585.test.jsx \
      scripts/page-smoke/guarantor-id-upload-weapp-3585.test.jsx \
      scripts/page-smoke/id-photo-flow-3160.test.jsx \
      scripts/page-smoke/guarantee-contract-h5-3520.test.jsx \
      scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx
  ) > "$vitest_log" 2>&1
  vitest_rc=$?
  info "r4 vitest_exit=$vitest_rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$vitest_log" | grep -E '^(.*Test Files  .*|.*Tests  .*)$' | tail -5 | sed 's/^/# /' || true

  # 3) fresh build:h5
  local h5_log="$WORK/r4-h5.log" h5_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:h5
  ) > "$h5_log" 2>&1
  h5_rc=$?
  info "r4 h5_build_exit=$h5_rc"
  tail -n 5 "$h5_log" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' | sed 's/^/# /' || true

  # 4) fresh build:weapp + wxml native HTML probe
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

  local ok=0
  if [ "$eslint_undef" = "0" ] && [ "$vitest_rc" = "0" ] && [ "$h5_rc" = "0" ] \
    && [ "$weapp_rc" = "0" ] && [ "$raw_count" = "0" ]; then
    ok=1
  fi

  emit R4_ESLINT_NOUNDEF "$eslint_undef"
  emit R4_VITEST_EXIT "$vitest_rc"
  emit R4_H5_BUILD_EXIT "$h5_rc"
  emit R4_WEAPP_BUILD_EXIT "$weapp_rc"
  emit R4_WEAPP_RAW_HTML_COUNT "$raw_count"
  emit R4_OK "$ok"

  expect R4_ESLINT_NOUNDEF "$eslint_undef" 0 || failed=1
  expect R4_VITEST_EXIT "$vitest_rc" 0 || failed=1
  expect R4_H5_BUILD_EXIT "$h5_rc" 0 || failed=1
  expect R4_WEAPP_BUILD_EXIT "$weapp_rc" 0 || failed=1
  expect R4_WEAPP_RAW_HTML_COUNT "$raw_count" 0 || failed=1
  expect R4_OK "$ok" 1 || failed=1
  return "$failed"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-h5-guarantor-upload.txt" ;;
    r2) artifact="$OUT_DIR/R2-weapp-guarantor-upload.txt" ;;
    r3) artifact="$OUT_DIR/R3-docs-source-guard.txt" ;;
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
  if [ "$row_rc" -ne 0 ]; then
    RESULT_LINE="RESULT: FAIL"
  fi
  printf '%s\n' "$RESULT_LINE" >> "$artifact"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$artifact"
  if [ "$row_rc" -ne 0 ] || [ "$FINISH_RC" -ne 0 ]; then rc_all=1; fi
done

exit "$rc_all"
