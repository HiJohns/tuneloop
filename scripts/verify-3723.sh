#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3723.sh — evidence runner for #3723
#   H5 创建维修服务单照片/视频「＋」与详情页评价区「＋」文件选择修复
#
# 用法：bash scripts/verify-3723.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3723/R1-h5-create-picker.txt
#   r2  docs/evidence/3723/R2-h5-review-picker.txt
#   r3  docs/evidence/3723/R3-regression-build.txt
#   r4  docs/evidence/3723/R4-static-baseline.txt
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3723/plan.md）。
#   * 重命令（vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3723.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3723.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3723
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-h5-create-picker.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-h5-review-picker.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-static-baseline.txt" ;;
  esac
}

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
  local dir="$1"
  [ -e "$dir/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -e "$dir/node_modules" ]
}

run_vitest_row() { # run_vitest_row <row> <filter> <token-prefix-token-list...>
  local row="$1" filter="$2"; shift 2
  local tokens=("$@")
  if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
  if ! node22_env >/dev/null; then return 2; fi
  local failed=0
  local log="$WORK/$row-vitest.log" rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/repair-service-filepicker-3723.test.jsx \
      -t "$filter"
  ) > "$log" 2>&1 || rc=$?
  info "$row vitest_exit=$rc"
  local tokens_file="$WORK/$row-tokens.txt"
  local token
  for token in "${tokens[@]}"; do
    strip_ansi "$log" | grep -oE "$token=[0-9-]+" >> "$tokens_file" || true
  done
  for token in "${tokens[@]}"; do
    local v
    v="$(tok "$tokens_file" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" 1 || failed=1
  done
  local exit_token row_prefix
  if [ "$row" = "r1" ]; then
    exit_token=H5_CREATE_VITEST_EXIT; row_prefix=H5_CREATE
  else
    exit_token=H5_DETAIL_VITEST_EXIT; row_prefix=H5_DETAIL
  fi
  local test_exit=0
  [ "$rc" -eq 0 ] || test_exit=1
  emit "$exit_token" "$test_exit"
  expect "$exit_token" "$test_exit" 0 || failed=1
  [ "$rc" = "0" ] || failed=1
  info "$row token_prefix=$row_prefix"
  if [ "$rc" -ne 0 ]; then
    echo "# vitest failure tail:" >&2
    strip_ansi "$log" | tail -n 100 >&2 || true
  fi
  return "$failed"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      run_vitest_row r1 "#3723 H5 create file picker" \
        H5_CREATE_PHOTO_PLUS_OPENS_INPUT \
        H5_CREATE_PHOTO_MULTI_SELECT \
        H5_CREATE_PHOTO_MAX6 \
        H5_CREATE_PHOTO_REMOVE \
        H5_CREATE_VIDEO_PLUS_OPENS_INPUT \
        H5_CREATE_VIDEO_SELECTED \
        H5_CREATE_SUBMIT_PAYLOAD
      ;;
    r2)
      run_vitest_row r2 "#3723 H5 detail review picker" \
        H5_DETAIL_REVIEW_PLUS_OPENS_INPUT \
        H5_DETAIL_REVIEW_PHOTO_PREVIEW \
        H5_DETAIL_REVIEW_PHOTO_REMOVE \
        H5_DETAIL_REVIEW_SUBMIT
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local mobile_eslint_log="$WORK/r3-mobile-eslint.log" mobile_eslint_json="$WORK/r3-mobile-eslint.json" mobile_eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$mobile_eslint_json" \
          src/pages/RepairServiceCreate.jsx \
          src/pages/RepairServiceDetail.jsx \
          scripts/page-smoke/repair-service-filepicker-3723.test.jsx
      ) > "$mobile_eslint_log" 2>&1 || mobile_eslint_rc=$?
      local mobile_no_undef=0
      mobile_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$mobile_eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local mobile_eslint_exit=0
      [ "$mobile_eslint_rc" -eq 0 ] || mobile_eslint_exit=1
      info "r3 mobile_eslint_rc=$mobile_eslint_rc no_undef=$mobile_no_undef"
      emit MOBILE_ESLINT_EXIT "$mobile_eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$mobile_no_undef"
      expect MOBILE_ESLINT_EXIT "$mobile_eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$mobile_no_undef" 0 || failed=1
      if [ "$mobile_eslint_rc" -ne 0 ]; then
        echo "# mobile eslint output tail:" >&2
        tail -n 30 "$mobile_eslint_log" >&2 || true
      fi

      local reg_log="$WORK/r3-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-filepicker-3723.test.jsx \
          scripts/page-smoke/repair-service-detail-3657.test.jsx \
          scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx \
          scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx \
          scripts/page-smoke/repair-service-complete-photo-3673.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 regression_rc=$reg_rc"
      emit MOBILE_VITEST_EXIT "$reg_exit"
      expect MOBILE_VITEST_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r3-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r3 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r3-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r3 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r3 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local failed=0
      local create_file="frontend-mobile/src/pages/RepairServiceCreate.jsx"
      local detail_file="frontend-mobile/src/pages/RepairServiceDetail.jsx"
      local base
      base="$(git merge-base origin/develop HEAD 2>/dev/null || true)"
      if [ -z "$base" ]; then
        echo "ERROR: cannot resolve origin/develop merge-base" >&2
        return 2
      fi
      local create_trigger detail_trigger hidden_kept postfix_overlay
      create_trigger="$(grep -cE 'onClick=\{\(\) => (photo|video)InputRef\.current\?\.click\(\)\}' "$create_file" 2>/dev/null || true)"
      detail_trigger="$(grep -cE 'onClick=\{\(\) => reviewPhotoInputRef\.current\?\.click\(\)\}' "$detail_file" 2>/dev/null || true)"
      hidden_kept="$( (grep -c 'className="hidden"' "$create_file" 2>/dev/null || true; grep -c 'className="hidden"' "$detail_file" 2>/dev/null || true) | awk '{s+=$1} END {print s+0}')"
      postfix_overlay="$( (grep -cF "position: 'absolute', inset: 0, opacity: 0" "$create_file" 2>/dev/null || true; grep -cF "position: 'absolute', inset: 0, opacity: 0" "$detail_file" 2>/dev/null || true) | awk '{s+=$1} END {print s+0}')"

      local base_create base_detail baseline_trigger baseline_overlay
      base_create="$WORK/base-create.jsx"
      base_detail="$WORK/base-detail.jsx"
      git show "$base:$create_file" > "$base_create" 2>/dev/null || { echo "ERROR: git show baseline create failed" >&2; return 2; }
      git show "$base:$detail_file" > "$base_detail" 2>/dev/null || { echo "ERROR: git show baseline detail failed" >&2; return 2; }
      baseline_trigger="$( (grep -c 'InputRef' "$base_create" 2>/dev/null || true; grep -c 'InputRef' "$base_detail" 2>/dev/null || true) | awk '{s+=$1} END {print s+0}')"
      baseline_overlay="$( (grep -cF "position: 'absolute', inset: 0, opacity: 0" "$base_create" 2>/dev/null || true; grep -cF "position: 'absolute', inset: 0, opacity: 0" "$base_detail" 2>/dev/null || true) | awk '{s+=$1} END {print s+0}')"

      info "r4 base=$base create_trigger=$create_trigger detail_trigger=$detail_trigger hidden_kept=$hidden_kept postfix_overlay=$postfix_overlay baseline_trigger=$baseline_trigger baseline_overlay=$baseline_overlay"
      emit CREATE_TRIGGER_HITS "$create_trigger"
      emit DETAIL_TRIGGER_HITS "$detail_trigger"
      emit HIDDEN_INPUTS_KEPT "$hidden_kept"
      emit POSTFIX_OVERLAY_HITS "$postfix_overlay"
      emit BASELINE_TRIGGER_HITS "$baseline_trigger"
      emit BASELINE_OVERLAY_HITS "$baseline_overlay"
      expect CREATE_TRIGGER_HITS "$create_trigger" 2 || failed=1
      expect DETAIL_TRIGGER_HITS "$detail_trigger" 1 || failed=1
      expect HIDDEN_INPUTS_KEPT "$hidden_kept" 3 || failed=1
      expect POSTFIX_OVERLAY_HITS "$postfix_overlay" 0 || failed=1
      expect BASELINE_TRIGGER_HITS "$baseline_trigger" 0 || failed=1
      expect BASELINE_OVERLAY_HITS "$baseline_overlay" 3 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
