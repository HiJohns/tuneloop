#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3520.sh — evidence runner for #3520
#   R1 docs/evidence/3520/R1-checkout-h5.txt
#   R2 docs/evidence/3520/R2-checkout-weapp.txt
#   R3 docs/evidence/3520/R3-template-docs.txt
#   R4 docs/evidence/3520/R4-weapp-build.txt
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3520.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3520.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3520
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

NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

FM="frontend-mobile"
TEMPLATE="$FM/public/deposit-waiver-guarantee-contract-template.pdf"
HELPER="$FM/src/utils/depositWaiver.js"
H5_CHECKOUT="$FM/src/pages/Checkout.jsx"
WEAPP_CHECKOUT="$FM/src/pages-weapp/Checkout.jsx"
UI_DOC="docs/spec/ui/ui.md"
CASES_DOC="docs/cases/lease.md"
FEATURES_DOC="docs/spec/features.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

WORK_BASE="${WORK_BASE:-$REPO/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

bit() { if [ "$1" = "1" ]; then printf 1; else printf 0; fi; }

row_render() { # <row>
  local row="$1" prefix="$2" test_file="$3" log rc
  verify_lib_provenance "$ISSUE" || return 2
  log="$WORK/$row.log"
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$test_file" ) >"$log" 2>&1
  rc=$?
  grep -E "^${prefix}_[A-Z0-9_]+=[0-9-]+$" "$log" || true
  if [ "$rc" != "0" ]; then
    echo "--- vitest failure tail ---"
    tail -n 40 "$log" || true
  fi
  verify_lib_finish "$ISSUE"
}

row_r1() {
  row_render r1 R1 scripts/page-smoke/guarantee-contract-h5-3520.test.jsx
}

row_r2() {
  row_render r2 R2 scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx
}

doc_contract_ok() {
  grep -q '担保合同' "$1" && grep -q '下载担保合同模板' "$1"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local template_exists=0 template_magic=0 template_size=0 helper_path=0
  local ui_doc=0 cases_doc=0 features_doc=0 diff_doc=0 old_copy_absent=1 neg_doc=0
  local size

  if [ -f "$TEMPLATE" ]; then template_exists=1; fi
  if [ -f "$TEMPLATE" ] && head -c 5 "$TEMPLATE" | grep -q '^%PDF-'; then template_magic=1; fi
  if [ -f "$TEMPLATE" ]; then
    size="$(wc -c < "$TEMPLATE" | tr -d ' ')"
    if [ "$size" -gt 2048 ]; then template_size=1; fi
    echo "TEMPLATE_SIZE_BYTES=$size"
  fi

  if grep -qF "GUARANTEE_CONTRACT_TEMPLATE_PATH = '/deposit-waiver-guarantee-contract-template.pdf'" "$HELPER" \
    && [ "$(basename "$TEMPLATE")" = "deposit-waiver-guarantee-contract-template.pdf" ]; then
    helper_path=1
  fi

  if doc_contract_ok "$UI_DOC"; then ui_doc=1; fi
  if doc_contract_ok "$CASES_DOC"; then cases_doc=1; fi
  if grep -q '担保合同' "$FEATURES_DOC" && grep -q '请上传担保合同' "$FEATURES_DOC"; then features_doc=1; fi
  if grep -q 'A33' "$DIFF_DOC" && grep -q 'downloadFile' "$DIFF_DOC" && grep -q 'openDocument' "$DIFF_DOC"; then diff_doc=1; fi

  if grep -qF '请上传其他证件照（学生证/工作证）' "$H5_CHECKOUT" "$WEAPP_CHECKOUT" 2>/dev/null; then old_copy_absent=0; fi
  if grep -qF '其他证件' "$H5_CHECKOUT" "$WEAPP_CHECKOUT" 2>/dev/null; then old_copy_absent=0; fi

  # Negative: a copy of ui.md with the contract wording stripped must fail the detector.
  grep -v '担保合同' "$UI_DOC" > "$WORK/neg-ui-3520.md" 2>/dev/null || true
  if doc_contract_ok "$WORK/neg-ui-3520.md"; then neg_doc=0; else neg_doc=1; fi

  local ok=0
  if [ "$template_exists" = 1 ] && [ "$template_magic" = 1 ] && [ "$template_size" = 1 ] \
    && [ "$helper_path" = 1 ] && [ "$ui_doc" = 1 ] && [ "$cases_doc" = 1 ] \
    && [ "$features_doc" = 1 ] && [ "$diff_doc" = 1 ] && [ "$old_copy_absent" = 1 ] \
    && [ "$neg_doc" = 1 ]; then
    ok=1
  fi

  verify_lib_emit "R3_TEMPLATE_EXISTS=$template_exists"
  verify_lib_emit "R3_TEMPLATE_PDF_MAGIC=$template_magic"
  verify_lib_emit "R3_TEMPLATE_SIZE_OK=$template_size"
  verify_lib_emit "R3_HELPER_PATH_MATCH=$helper_path"
  verify_lib_emit "R3_UI_DOC=$ui_doc"
  verify_lib_emit "R3_CASES_DOC=$cases_doc"
  verify_lib_emit "R3_FEATURES_DOC=$features_doc"
  verify_lib_emit "R3_H5_WEAPP_DIFF_DOC=$diff_doc"
  verify_lib_emit "R3_OLD_COPY_ABSENT=$old_copy_absent"
  verify_lib_emit "R3_NEG_MISSING_DOC_TEXT=$neg_doc"
  verify_lib_emit "R3_OK=$ok"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local build_log="$WORK/r4-build.log" rc=0 native_tags=0 bundle=0
  local eslint_log="$WORK/r4-eslint.log" eslint_rc=0 no_undef=0
  local reg_log="$WORK/r4-idphoto.log" reg_rc=0 idphoto=0 ok=0

  ( cd "$FM" && heavy npm run build:weapp ) >"$build_log" 2>&1
  rc=$?
  if [ "$rc" != "0" ]; then
    echo "--- build:weapp failure tail ---"
    tail -n 40 "$build_log" || true
  fi

  native_tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  native_tags="${native_tags:-0}"

  # weapp bundle may emit UTF-8 raw or \uXXXX-escaped Chinese strings.
  if grep -rqE '下载担保合同模板|担保合同|\\u4e0b\\u8f7d\\u62c5\\u4fdd\\u5408\\u540c\\u6a21\\u677f|\\u62c5\\u4fdd\\u5408\\u540c' "$FM/dist-weapp" --include='*.js' 2>/dev/null; then
    bundle=1
  fi

  ( cd "$FM" && heavy npx eslint src/pages/Checkout.jsx src/pages-weapp/Checkout.jsx src/components/IdPhotoUploader.jsx src/utils/depositWaiver.js ) >"$eslint_log" 2>&1
  eslint_rc=$?
  no_undef="$(grep -c 'no-undef' "$eslint_log" || true)"
  [ -n "$no_undef" ] || no_undef=0

  ( cd "$FM" && heavy npx vitest run --config vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx ) >"$reg_log" 2>&1
  reg_rc=$?
  if [ "$reg_rc" = "0" ]; then idphoto=1; fi

  if [ "$rc" = "0" ] && [ "$native_tags" = "0" ] && [ "$bundle" = "1" ] && [ "$no_undef" = "0" ] && [ "$idphoto" = "1" ]; then
    ok=1
  fi

  verify_lib_emit "R4_BUILD_EXIT=$rc"
  verify_lib_emit "R4_NATIVE_WXML_HITS=$native_tags"
  verify_lib_emit "R4_BUNDLE_CONTRACT=$bundle"
  verify_lib_emit "R4_ESLINT_NOUNDEF=$no_undef"
  verify_lib_emit "R4_IDPHOTO_REGRESSION=$idphoto"
  verify_lib_emit "R4_OK=$ok"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-checkout-h5.txt" ;;
    r2) artifact="$OUT_DIR/R2-checkout-weapp.txt" ;;
    r3) artifact="$OUT_DIR/R3-template-docs.txt" ;;
    r4) artifact="$OUT_DIR/R4-weapp-build.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done
exit "$rc_all"
