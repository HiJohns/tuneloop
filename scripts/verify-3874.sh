#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3874.sh — evidence runner for #3874
#   （首页轮播缺失文件/0 比例兜底、PC 缩略图缺失占位与排序稳定）
#
# 用法：bash scripts/verify-3874.sh <r1|r2|r3|r4|r5|all>
#   r1  docs/evidence/3874/R1-backend-banner-fallback.txt
#   r2  docs/evidence/3874/R2-weapp-banner-ratio.txt
#   r3  docs/evidence/3874/R3-pc-banner-thumbnail.txt
#   r4  docs/evidence/3874/R4-build-regression.txt
#   r5  docs/evidence/3874/R5-docs-sync.txt
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#   （verify_lib_finish 对账；token 唯一源 = docs/evidence/3874/plan.md）。
#   重命令（go test / go build / go test ./... -run '^$' / vitest / node / eslint）
#   经 heavy-run.sh --scope host 单条持锁；只跑定向用例，不跑全量套件。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3874.sh <r1|r2|r3|r4|r5|all>" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3874.sh <r1|r2|r3|r4|r5|all>" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3874
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:MISSING_INFRA heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

heavy() {
  bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
}

node22() {
  if [ -s "$HOME/.nvm/nvm.sh" ]; then
    # shellcheck disable=SC1090
    source "$HOME/.nvm/nvm.sh"
    nvm use 22 >/dev/null 2>&1 || true
  fi
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/tmp"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() { # log name default
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null \
    | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-$3}"
}

expect() { # name actual expected
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

strip_ansi() { sed -E $'s/\x1b\[[0-9;]*[A-Za-z]//g' "$1"; }

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-backend-banner-fallback.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-weapp-banner-ratio.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-banner-thumbnail.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-build-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-sync.txt" ;;
  esac
}

run_row() {
  local row="$1"
  local failed=0

  case "$row" in
    r1)
      go_env
      local selector='^(TestBanner_PublicMissingFileFallbackRatio3874|TestBanner_PublicDecodeFailureFallbackRatio3874|TestBanner_PublicValidFileRatio3874|TestBanner_AdminListFileExistsFlag3874|TestBanner_ListSortTieBreakStable3874)$'
      local log="$WORK/r1.log" rc
      ( cd "$REPO/backend" && heavy go test ./handlers -run "$selector" -count=1 -v ) > "$log" 2>&1
      rc=$?
      strip_ansi "$log" > "$log.clean"
      grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
        | sed 's/^/# R1 /' || true
      info "go test ./handlers -run '$selector' exit=$rc"
      [ "$rc" = "0" ] || failed=1
      local m c v a s
      m="$(tok "$log.clean" BANNER_MISSING_FILE_FALLBACK_RATIO 0)"
      c="$(tok "$log.clean" BANNER_CORRUPT_FILE_FALLBACK_RATIO 0)"
      v="$(tok "$log.clean" BANNER_VALID_FILE_RATIO 0)"
      a="$(tok "$log.clean" BANNER_ADMIN_FILE_EXISTS_FLAG 0)"
      s="$(tok "$log.clean" BANNER_SORT_TIEBREAK_STABLE 0)"
      emit BANNER_MISSING_FILE_FALLBACK_RATIO "$m"
      emit BANNER_CORRUPT_FILE_FALLBACK_RATIO "$c"
      emit BANNER_VALID_FILE_RATIO "$v"
      emit BANNER_ADMIN_FILE_EXISTS_FLAG "$a"
      emit BANNER_SORT_TIEBREAK_STABLE "$s"
      expect BANNER_MISSING_FILE_FALLBACK_RATIO "$m" 1 || failed=1
      expect BANNER_CORRUPT_FILE_FALLBACK_RATIO "$c" 1 || failed=1
      expect BANNER_VALID_FILE_RATIO "$v" 1 || failed=1
      expect BANNER_ADMIN_FILE_EXISTS_FLAG "$a" 1 || failed=1
      expect BANNER_SORT_TIEBREAK_STABLE "$s" 1 || failed=1
      emit R1_EXIT "$rc"
      expect R1_EXIT "$rc" 0 || failed=1
      return "$failed"
      ;;

    r2)
      local log="$WORK/r2.log" rc
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/home-banner-ratio-3874.test.jsx
      ) > "$log" 2>&1
      rc=$?
      strip_ansi "$log" > "$log.clean"
      grep -E 'Test Files|Tests  |# (pass|fail)|passed|failed' "$log.clean" \
        | sed 's/^/# R2 vitest /' || true
      info "vitest home-banner-ratio-3874.test.jsx exit=$rc"
      [ "$rc" = "0" ] || failed=1
      local nohf width wide narrow errors
      nohf="$(tok "$log.clean" WEAPP_MISSING_RATIO_NO_HEIGHTFIX 0)"
      width="$(tok "$log.clean" WEAPP_MISSING_RATIO_WIDTHFIX_FULL_WIDTH 0)"
      wide="$(tok "$log.clean" WEAPP_VALID_WIDE_RATIO_WIDTHFIX 0)"
      narrow="$(tok "$log.clean" WEAPP_NARROW_PORTRAIT_HEIGHTFIX 0)"
      errors="$(tok "$log.clean" WEAPP_RENDER_ERRORS 1)"
      emit WEAPP_MISSING_RATIO_NO_HEIGHTFIX "$nohf"
      emit WEAPP_MISSING_RATIO_WIDTHFIX_FULL_WIDTH "$width"
      emit WEAPP_VALID_WIDE_RATIO_WIDTHFIX "$wide"
      emit WEAPP_NARROW_PORTRAIT_HEIGHTFIX "$narrow"
      emit WEAPP_RENDER_ERRORS "$errors"
      expect WEAPP_MISSING_RATIO_NO_HEIGHTFIX "$nohf" 1 || failed=1
      expect WEAPP_MISSING_RATIO_WIDTHFIX_FULL_WIDTH "$width" 1 || failed=1
      expect WEAPP_VALID_WIDE_RATIO_WIDTHFIX "$wide" 1 || failed=1
      expect WEAPP_NARROW_PORTRAIT_HEIGHTFIX "$narrow" 1 || failed=1
      expect WEAPP_RENDER_ERRORS "$errors" 0 || failed=1
      emit R2_EXIT "$rc"
      expect R2_EXIT "$rc" 0 || failed=1
      return "$failed"
      ;;

    r3)
      local log="$WORK/r3.log" rc
      (
        cd "$REPO/frontend-pc" || exit 2
        node22
        heavy node --test tests/bannerThumbnail-3874.test.mjs
      ) > "$log" 2>&1
      rc=$?
      strip_ansi "$log" > "$log.clean"
      grep -E '^# (tests|pass|fail)|^(ok|not ok) ' "$log.clean" \
        | sed 's/^/# R3 node /' || true
      info "node --test tests/bannerThumbnail-3874.test.mjs exit=$rc"
      [ "$rc" = "0" ] || failed=1
      local ph warn img nowarn
      ph="$(tok "$log.clean" PC_MISSING_FILE_PLACEHOLDER_VISIBLE 0)"
      warn="$(tok "$log.clean" PC_MISSING_FILE_WARNING_TEXT 0)"
      img="$(tok "$log.clean" PC_EXISTING_FILE_RENDERS_IMAGE 0)"
      nowarn="$(tok "$log.clean" PC_EXISTING_FILE_NO_WARNING 0)"
      emit PC_MISSING_FILE_PLACEHOLDER_VISIBLE "$ph"
      emit PC_MISSING_FILE_WARNING_TEXT "$warn"
      emit PC_EXISTING_FILE_RENDERS_IMAGE "$img"
      emit PC_EXISTING_FILE_NO_WARNING "$nowarn"
      expect PC_MISSING_FILE_PLACEHOLDER_VISIBLE "$ph" 1 || failed=1
      expect PC_MISSING_FILE_WARNING_TEXT "$warn" 1 || failed=1
      expect PC_EXISTING_FILE_RENDERS_IMAGE "$img" 1 || failed=1
      expect PC_EXISTING_FILE_NO_WARNING "$nowarn" 1 || failed=1
      emit R3_EXIT "$rc"
      expect R3_EXIT "$rc" 0 || failed=1
      return "$failed"
      ;;

    r4)
      go_env
      local build_log="$WORK/r4-build.log" smoke_log="$WORK/r4-smoke.log" lint_log="$WORK/r4-lint.log"
      local build_rc smoke_rc lint_rc

      ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
      build_rc=$?
      [ "$build_rc" = "0" ] || { tail -20 "$build_log" | sed 's/^/# R4 build /' || true; failed=1; }
      info "cd backend && go build ./... exit=$build_rc"

      ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
      smoke_rc=$?
      [ "$smoke_rc" = "0" ] || { tail -30 "$smoke_log" | sed 's/^/# R4 compile-smoke /' || true; failed=1; }
      info "cd backend && go test ./... -run '^$' -count=1 exit=$smoke_rc"

      (
        cd "$REPO/frontend-mobile" || exit 2
        node22
        heavy ./node_modules/.bin/eslint src/pages-weapp/Home.jsx src/utils/bannerLayout.js
      ) > "$lint_log" 2>&1
      lint_rc=$?
      [ "$lint_rc" = "0" ] || { tail -30 "$lint_log" | sed 's/^/# R4 eslint /' || true; failed=1; }
      info "eslint Home.jsx bannerLayout.js exit=$lint_rc"

      emit GO3874_BUILD_EXIT "$build_rc"
      emit GO3874_COMPILE_SMOKE_EXIT "$smoke_rc"
      emit FE3874_ESLINT_EXIT "$lint_rc"
      expect GO3874_BUILD_EXIT "$build_rc" 0 || failed=1
      expect GO3874_COMPILE_SMOKE_EXIT "$smoke_rc" 0 || failed=1
      expect FE3874_ESLINT_EXIT "$lint_rc" 0 || failed=1
      local r4_exit=0
      [ "$failed" = "0" ] || r4_exit=1
      emit R4_EXIT "$r4_exit"
      expect R4_EXIT "$r4_exit" 0 || failed=1
      return "$failed"
      ;;

    r5)
      local ui="docs/spec/ui/ui.md" fp="docs/topics/frontpage.md"
      local t_ui_ratio=0 t_ui_exists=0 t_fp_ratio=0 t_old_removed=0
      if grep -qF 'aspect_ratio' "$ui" && grep -qF '750/456' "$ui" && \
         grep -qF 'heightFix' "$ui" && grep -qF 'widthFix' "$ui"; then
        t_ui_ratio=1
      fi
      if grep -qF 'file_exists' "$ui" && grep -qF '图片缺失' "$ui" && \
         grep -qF '图片文件缺失' "$ui" && grep -qF 'sort_order asc, created_at asc, id asc' "$ui"; then
        t_ui_exists=1
      fi
      if grep -qF '750/456' "$fp" && grep -qF 'computeBannerBottom' "$fp" && \
         grep -qF 'heightFix' "$fp" && grep -qF 'aspect_ratio' "$fp"; then
        t_fp_ratio=1
      fi
      if ! grep -qF 'if (ratio)' "$fp" && ! grep -qF 'const ratio = banners' "$fp"; then
        t_old_removed=1
      fi
      emit DOC_UI_BANNER_ASPECT_FALLBACK "$t_ui_ratio"
      emit DOC_UI_BANNER_FILE_EXISTS "$t_ui_exists"
      emit DOC_FRONTPAGE_BANNER_ASPECT_FALLBACK "$t_fp_ratio"
      emit DOC_OLD_BANNER_RATIO_FALLBACK_REMOVED "$t_old_removed"
      expect DOC_UI_BANNER_ASPECT_FALLBACK "$t_ui_ratio" 1 || failed=1
      expect DOC_UI_BANNER_FILE_EXISTS "$t_ui_exists" 1 || failed=1
      expect DOC_FRONTPAGE_BANNER_ASPECT_FALLBACK "$t_fp_ratio" 1 || failed=1
      expect DOC_OLD_BANNER_RATIO_FALLBACK_REMOVED "$t_old_removed" 1 || failed=1
      local r5_exit=0
      [ "$failed" = "0" ] || r5_exit=1
      emit R5_EXIT "$r5_exit"
      expect R5_EXIT "$r5_exit" 0 || failed=1
      return "$failed"
      ;;

    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5; do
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
    grep -E '^CHECK:.*MISMATCH' "$body" >&2 || true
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
