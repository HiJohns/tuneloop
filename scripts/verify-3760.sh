#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3760.sh — evidence runner for #3760
#   MyLeases filter persistence across order-detail return (H5 URL + weapp storage)
#
# 用法：bash scripts/verify-3760.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3760/R1-h5-filter-persist.txt
#       Node 22 vitest jsdom 真实 render/路由 H5 场景
#   r2  docs/evidence/3760/R2-weapp-filter-persist.txt
#       Node 22 vitest jsdom 真实 render/持久化 weapp 场景
#   r3  docs/evidence/3760/R3-regression-build.txt
#       Node 22 ESLint + 4 文件定向回归 + 纯契约单测 + fresh H5/weapp 构建 + wxml 探针
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3760/plan.md）。
#   * 重命令（vitest/eslint/node --test/build）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3); shift ;;
    *)
      echo "usage: bash scripts/verify-3760.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3760.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3760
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
    r1) printf '%s\n' "$OUT_DIR/R1-h5-filter-persist.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-weapp-filter-persist.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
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

run_vitest_row() { # run_vitest_row <row> <filter> <tokens...>
  local row="$1" filter="$2"
  shift 2
  local tokens=("$@")
  local log="$WORK/${row}-vitest.log" rc=0
  local raw_tokens="$WORK/${row}-tokens-raw.txt"
  : > "$raw_tokens"
  (
    cd "$MOBILE_DIR" || exit 2
    VERIFY_TOKEN_FILE="$raw_tokens" heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/my-leases-filter-persist-3760.test.jsx -t "$filter"
  ) > "$log" 2>&1 || rc=$?
  info "${row} vitest_rc=$rc"
  local merged="$WORK/${row}-tokens.txt"
  strip_ansi "$log" | grep -oE '([A-Z][A-Z0-9_]*)=[0-9-]+' > "$merged" || true
  if [ -s "$raw_tokens" ]; then
    grep -oE '([A-Z][A-Z0-9_]*)=[0-9-]+' "$raw_tokens" >> "$merged" || true
  fi
  local failed=0 token v
  for token in "${tokens[@]}"; do
    v="$(tok "$merged" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" 1 || failed=1
  done
  local vitest_exit=0
  [ "$rc" -eq 0 ] || vitest_exit=1
  local exit_token="R1_VITEST_EXIT"
  [ "$row" = "r1" ] || exit_token="R2_VITEST_EXIT"
  emit "$exit_token" "$vitest_exit"
  expect "$exit_token" "$vitest_exit" 0 || failed=1
  if [ "$rc" -ne 0 ]; then
    echo "# ${row} vitest failure tail:" >&2
    strip_ansi "$log" | tail -n 120 >&2 || true
  fi
  return "$failed"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      run_vitest_row "r1" "#3760 H5" \
        H5_RETURN_TAB_PERSISTED \
        H5_RETURN_SUBFILTER_PERSISTED \
        H5_RETURN_NOT_ACTIVE \
        H5_STALE_STATUS_CLEARED \
        H5_ENTRY_IN_LEASE \
        H5_ENTRY_COMPLETED || return 1
      return 0
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      run_vitest_row "r2" "#3760 WEAPP" \
        WEAPP_FRESH_DEFAULT_ALL \
        WEAPP_STACK_RETURN_KEEPS_FILTER \
        WEAPP_REMOUNT_RESTORES_FILTER \
        WEAPP_PARAM_OVERRIDES_STORED \
        WEAPP_STALE_FILTER_NOT_USED \
        WEAPP_INVALID_STORAGE_FALLBACK || return 1
      return 0
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/MyLeases.jsx \
          src/pages-weapp/MyLeases.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_undef=-1
      eslint_undef="$(node -e '
        const fs = require("fs");
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          let n = 0;
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
          console.log(n);
        } catch (e) { console.log(-1); }
      ' "$eslint_json" 2>/dev/null || echo -1)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 eslint_rc=$eslint_rc no_undef=$eslint_undef"
      emit R3_ESLINT_EXIT "$eslint_exit"
      emit R3_ESLINT_UNDEF "$eslint_undef"
      expect R3_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect R3_ESLINT_UNDEF "$eslint_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local regression_files=(
        scripts/page-smoke/my-leases-filter-persist-3760.test.jsx
        scripts/page-smoke/my-leases-filter-unify-3790.test.jsx
        scripts/page-smoke/h5-scroll-family-3376.test.jsx
        scripts/page-smoke/scroll-pagination-3372.test.jsx
      )
      local file_count=0 f
      for f in "${regression_files[@]}"; do
        [ -f "$MOBILE_DIR/$f" ] && file_count=$((file_count + 1))
      done
      local regression_log="$WORK/r3-regression.log" regression_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${regression_files[@]}"
      ) > "$regression_log" 2>&1 || regression_rc=$?
      local regression_exit=0
      [ "$regression_rc" -eq 0 ] || regression_exit=1
      info "r3 regression_rc=$regression_rc files=$file_count"
      emit R3_REGRESSION_TESTS "$file_count"
      emit R3_REGRESSION_EXIT "$regression_exit"
      expect R3_REGRESSION_TESTS "$file_count" 4 || failed=1
      expect R3_REGRESSION_EXIT "$regression_exit" 0 || failed=1
      if [ "$regression_rc" -ne 0 ]; then
        echo "# r3 regression failure tail:" >&2
        strip_ansi "$regression_log" | tail -n 120 >&2 || true
      fi

      local unit_log="$WORK/r3-filter-unit.log" unit_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy node --test src/utils/leaseFilters.test.mjs
      ) > "$unit_log" 2>&1 || unit_rc=$?
      local unit_exit=0
      [ "$unit_rc" -eq 0 ] || unit_exit=1
      info "r3 filter_unit_rc=$unit_rc"
      emit R3_FILTER_UNIT_EXIT "$unit_exit"
      expect R3_FILTER_UNIT_EXIT "$unit_exit" 0 || failed=1
      if [ "$unit_rc" -ne 0 ]; then
        echo "# r3 filter unit failure tail:" >&2
        strip_ansi "$unit_log" | tail -n 80 >&2 || true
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
      emit R3_H5_BUILD_EXIT "$h5_exit"
      expect R3_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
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
      emit R3_WEAPP_BUILD_EXIT "$weapp_exit"
      expect R3_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local raw_html_count=-1
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      fi
      info "r3 weapp_raw_html=$raw_html_count"
      emit R3_WEAPP_RAW_HTML "$raw_html_count"
      expect R3_WEAPP_RAW_HTML "$raw_html_count" 0 || failed=1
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
  for m in r1 r2 r3; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3; do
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
