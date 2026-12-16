#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3558.sh — evidence runner for #3558
#   H5 /register 与 /checkout 省市区级联：直辖市隐藏第三「区」下拉框
#
# 用法：bash scripts/verify-3558.sh <r1..r9|all|finalize> [<row> ...]
#   r1  docs/evidence/3558/R1-register-municipal.txt      Register 直辖市两框/两列/负例夹具
#   r2  docs/evidence/3558/R2-register-province.txt       Register 普通省份三框 + 切直辖市重置
#   r3  docs/evidence/3558/R3-register-submit.txt         Register 直辖市保存地址 district 空
#   r4  docs/evidence/3558/R4-checkout-single-municipal.txt  Single 直辖市两框/grid-cols-2/保存 district 空
#   r5  docs/evidence/3558/R5-checkout-single-province.txt   Single 普通省份三框/grid-cols-3/区可选
#   r6  docs/evidence/3558/R6-checkout-batch-municipal.txt   Batch 直辖市两框/grid-cols-2
#   r7  docs/evidence/3558/R7-checkout-batch-province.txt    Batch 普通省份三框/grid-cols-3/区可选
#   r8  docs/evidence/3558/R8-smoke-eslint.txt               全量 page-smoke + 改动文件 ESLint no-undef=0
#   r9  docs/evidence/3558/R9-h5-build.txt                   H5 Vite 生产构建
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
# （verify_lib_finish 按 docs/evidence/3558/plan.md 的 ## Evidence Contract 对账）。
# 重命令经 heavy-run.sh --scope host 单条持锁；Node 22 自动探测。
# =============================================================================
set -uo pipefail

ROWS=()
FINALIZE_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7 r8 r9); shift ;;
    finalize) FINALIZE_ONLY=1; shift ;;
    r[1-9]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3558.sh <r1..r9|all|finalize> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "$FINALIZE_ONLY" = "0" ] && [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3558.sh <r1..r9|all|finalize> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3558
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

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-register-municipal.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-register-province.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-register-submit.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-checkout-single-municipal.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-checkout-single-province.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-checkout-batch-municipal.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-checkout-batch-province.txt" ;;
    r8) printf '%s\n' "$OUT_DIR/R8-smoke-eslint.txt" ;;
    r9) printf '%s\n' "$OUT_DIR/R9-h5-build.txt" ;;
    *) return 1 ;;
  esac
}

tokens_for() {
  case "$1" in
    r1) printf '%s\n' "R1_MUNICIPAL_TWO_SELECTS R1_MUNICIPAL_NO_DISTRICT_OPTION R1_MUNICIPAL_TWO_COLUMN R1_LEGACY_EMPTY_THIRD_DETECTED R1_RENDER_FATAL" ;;
    r2) printf '%s\n' "R2_PROVINCE_THREE_SELECTS R2_PROVINCE_THREE_COLUMN R2_DISTRICT_SELECTABLE R2_MUNICIPAL_SWITCH_RESET R2_RENDER_FATAL" ;;
    r3) printf '%s\n' "R3_SUBMIT_PROVINCE_MUNICIPAL R3_SUBMIT_CITY_DISTRICT_LEVEL R3_SUBMIT_DISTRICT_EMPTY R3_SUBMIT_SAVE_OK R3_RENDER_FATAL" ;;
    r4) printf '%s\n' "R4_SINGLE_MUNICIPAL_TWO_SELECTS R4_SINGLE_MUNICIPAL_GRID_TWO R4_SINGLE_SAVE_DISTRICT_EMPTY R4_RENDER_FATAL" ;;
    r5) printf '%s\n' "R5_SINGLE_PROVINCE_THREE_SELECTS R5_SINGLE_PROVINCE_GRID_THREE R5_SINGLE_DISTRICT_SELECTABLE R5_RENDER_FATAL" ;;
    r6) printf '%s\n' "R6_BATCH_MUNICIPAL_TWO_SELECTS R6_BATCH_MUNICIPAL_GRID_TWO R6_RENDER_FATAL" ;;
    r7) printf '%s\n' "R7_BATCH_PROVINCE_THREE_SELECTS R7_BATCH_PROVINCE_GRID_THREE R7_BATCH_DISTRICT_SELECTABLE R7_RENDER_FATAL" ;;
    r8) printf '%s\n' "R8_SMOKE_EXIT R8_ESLINT_EXIT R8_ESLINT_NO_UNDEF" ;;
    r9) printf '%s\n' "R9_H5_BUILD_EXIT R9_H5_BUILD_BUNDLE" ;;
    *) return 1 ;;
  esac
}

row_vitest() { # <file> <pattern> <log-name>
  local file="$1" pattern="$2" tag="$3"
  local log="$WORK/$tag.log" clean="$WORK/$tag.clean" rc=0
  if ensure_frontend_deps && node22_env; then
    (
      cd "$MOBILE_DIR" || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js "scripts/page-smoke/$file" -t "$pattern" --reporter=verbose
    ) > "$log" 2>&1
    rc=$?
  else
    rc=2
  fi
  strip_ansi "$log" > "$clean"
  info "$tag vitest_exit=$rc"
  return 0
}

emit_row_tokens() { # <row> <clean-log>
  local row="$1" clean="$2" t name
  for t in $(tokens_for "$row"); do
    name="$t"
    local fallback=0
    case "$name" in *_RENDER_FATAL) fallback=0 ;; esac
    emit "$name" "$(log_token "$name" "$clean" "$fallback")"
  done
}

run_vitest_row() { # <row> <file> <pattern>
  local row="$1" file="$2" pattern="$3"
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    info "$row vitest_exit=2"
    local t
    for t in $(tokens_for "$row"); do emit "$t" 0; done
    return 2
  fi
  row_vitest "$file" "$pattern" "$row"
  local clean="$WORK/$row.clean"
  emit_row_tokens "$row" "$clean"
  return 0
}

row_r1() { run_vitest_row r1 register-region-3558.test.jsx '^R1'; }
row_r2() { run_vitest_row r2 register-region-3558.test.jsx '^R2'; }
row_r3() { run_vitest_row r3 register-region-3558.test.jsx '^R3'; }
row_r4() { run_vitest_row r4 checkout-region-3558.test.jsx '^R4'; }
row_r5() { run_vitest_row r5 checkout-region-3558.test.jsx '^R5'; }
row_r6() { run_vitest_row r6 checkout-region-3558.test.jsx '^R6'; }
row_r7() { run_vitest_row r7 checkout-region-3558.test.jsx '^R7'; }

row_r8() {
  if ! ensure_frontend_deps || ! node22_env; then
    echo "MISSING_INFRA: frontend-mobile/node_modules or Node 22 missing" >&2
    info "r8 smoke_exit=2 eslint_exit=2 no_undef=999"
    emit R8_SMOKE_EXIT 2
    emit R8_ESLINT_EXIT 2
    emit R8_ESLINT_NO_UNDEF 999
    return 2
  fi
  local smoke_log="$WORK/r8-smoke.log" smoke_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy npm run smoke
  ) > "$smoke_log" 2>&1
  smoke_rc=$?

  local eslint_json="$WORK/r8-eslint.json" eslint_err="$WORK/r8-eslint.err" eslint_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/eslint src/pages/Register.jsx src/pages/Checkout.jsx -f json
  ) > "$eslint_json" 2> "$eslint_err"
  eslint_rc=$?

  local no_undef=999
  no_undef="$(node -e '
    const fs = require("fs")
    let total = 0
    let raw = ""
    try { raw = fs.readFileSync(process.argv[1], "utf8") } catch (e) { process.stdout.write("999"); process.exit(0) }
    if (!raw.trim()) { process.stdout.write("999"); process.exit(0) }
    try {
      const arr = JSON.parse(raw)
      for (const x of arr) for (const m of (x.messages || [])) if (m.ruleId === "no-undef") total++
    } catch (e) { process.stdout.write("999"); process.exit(0) }
    process.stdout.write(String(total))
  ' "$eslint_json" 2>/dev/null)"
  [ -n "$no_undef" ] || no_undef=999

  local eslint_exit=1
  [ "$eslint_rc" = "0" ] && eslint_exit=0

  info "r8 smoke_exit=$smoke_rc eslint_raw_exit=$eslint_rc no_undef=$no_undef"
  emit R8_SMOKE_EXIT "$smoke_rc"
  emit R8_ESLINT_EXIT "$eslint_exit"
  emit R8_ESLINT_NO_UNDEF "$no_undef"
  return 0
}

row_r9() {
  if ! ensure_frontend_deps || ! node22_env; then
    echo "MISSING_INFRA: frontend-mobile/node_modules or Node 22 missing" >&2
    info "r9 build_exit=2 bundle=0"
    emit R9_H5_BUILD_EXIT 2
    emit R9_H5_BUILD_BUNDLE 0
    return 2
  fi
  local build_log="$WORK/r9-build.log" build_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy npm run build
  ) > "$build_log" 2>&1
  build_rc=$?

  local bundle=0
  if [ -f "$MOBILE_DIR/dist/index.html" ] && \
     find "$MOBILE_DIR/dist/assets" -maxdepth 1 -type f -name '*.js' 2>/dev/null | grep -q .; then
    bundle=1
  fi

  info "r9 build_exit=$build_rc bundle=$bundle"
  emit R9_H5_BUILD_EXIT "$build_rc"
  emit R9_H5_BUILD_BUNDLE "$bundle"
  return 0
}

write_artifact() { # <row> <row_rc>
  local row="$1" artifact
  artifact="$(artifact_for "$row")"
  {
    verify_lib_provenance "$ISSUE"
    cat "$BODY"
  } > "$artifact"
}

finalize_results() {
  local out rc result a tmp
  out="$(verify_lib_finish "$ISSUE" 2>&1)"
  rc=$?
  result="$(printf '%s\n' "$out" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$result" ] || result="RESULT: FAIL"
  printf '%s\n' "$out"
  local row
  for row in r1 r2 r3 r4 r5 r6 r7 r8 r9; do
    a="$(artifact_for "$row")"
    [ -f "$a" ] || continue
    tmp="$a.tmp"
    grep -vE '^RESULT: (PASS|FAIL)$' "$a" > "$tmp" || true
    printf '%s\n' "$result" >> "$tmp"
    mv "$tmp" "$a"
  done
  return "$rc"
}

if [ "$FINALIZE_ONLY" = "1" ]; then
  finalize_results
  exit $?
fi

rc_all=0
for row in "${ROWS[@]}"; do
  : > "$BODY"
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    r6) row_r6 ;;
    r7) row_r7 ;;
    r8) row_r8 ;;
    r9) row_r9 ;;
  esac
  row_rc=$?
  write_artifact "$row" "$row_rc"
  ARTIFACT="$(artifact_for "$row")"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"
  if [ "$row_rc" -ne 0 ]; then rc_all=1; fi
done

finalize_results
fin_rc=$?
if [ "$fin_rc" -ne 0 ]; then rc_all=1; fi
exit "$rc_all"
