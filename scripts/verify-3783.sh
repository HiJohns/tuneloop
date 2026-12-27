#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3783.sh — evidence runner for #3783
#   PC 员工乐器详情禁用提示引导 H5/微信小程序（不再提示切换顾客身份）
#
# 用法：bash scripts/verify-3783.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3783/R1-pc-copy.txt
#       Node 22 node --test 纯函数：PC 40312 新文案 + 解析链 + mobile 字面量不变
#       + 旧文案负例（staffOrderPcCopy-3783 / staffOrderMessage-2998）
#   r2  docs/evidence/3783/R2-wiring-static.txt
#       Node 22 node --test 源码接线断言：页面禁用/Alert/守卫先于 POST/catch resolver +
#       后端单件与 batch 门控 + mobile 未变 + 三条注入负例
#   r3  docs/evidence/3783/R3-docs-disposition.txt
#       只读 Node 静态审计：ui.md §3.30/§3.32、api.md 40312 契约不变、mobile 规格保留
#   r4  docs/evidence/3783/R4-lint-build.txt
#       Node 22：改动源文件 ESLint（errorCount=0）+ frontend-pc 生产构建（heavy-run）
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
# （verify_lib_finish 对账；token 唯一源 = docs/evidence/3783/plan.md）。
# 重命令（eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3783.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3783.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3783
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
BASE_REF="${BASE_REF:-origin/develop}"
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
export FIX_REF BASE_REF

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
    r1) printf '%s\n' "$OUT_DIR/R1-pc-copy.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-wiring-static.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-docs-disposition.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-lint-build.txt" ;;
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

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r1-node-test.log" rc=0
      (
        cd "$PC_DIR" || exit 2
        node --test tests/staffOrderPcCopy-3783.test.mjs tests/staffOrderMessage-2998.test.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r1 node_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE 'R1_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        R1_PC_COPY_EXACT
        R1_GUIDES_PC_BACKEND
        R1_GUIDES_H5_WEAPP
        R1_NO_SWITCH_PROMPT
        R1_ASCII_NOT_LEAKED
        R1_EMPTY_MSG_USES_CODE_MAP
        R1_BACKEND_OLD_MSG_MAPS_PC_COPY
        R1_BACKEND_MSG_LAYER_MESSAGE_MAP
        R1_MOBILE_COPY_UNCHANGED
        R1_NEGATIVE_OLD_COPY_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R1_TEST_EXIT "$test_exit"
      expect R1_TEST_EXIT "$test_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# node --test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r2-node-test.log" rc=0
      (
        cd "$PC_DIR" || exit 2
        node --test tests/staffOrderPcWiring-3783.test.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r2 node_test_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE 'R2_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        R2_HINT_USES_CODE_MAP
        R2_BUTTON_DISABLED_PRESERVED
        R2_HINT_ALERT_PRESENT
        R2_GUARD_BEFORE_POST
        R2_CATCH_USES_RESOLVER
        R2_NO_OLD_COPY_IN_PAGE
        R2_BACKEND_GATE_PRESERVED
        R2_BACKEND_DUAL_PATH
        R2_MOBILE_UI_UNCHANGED
        R2_NEGATIVE_OLD_HINT_RED
        R2_NEGATIVE_NO_HINT_RED
        R2_NEGATIVE_NO_GUARD_RED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R2_WIRING_EXIT "$test_exit"
      expect R2_WIRING_EXIT "$test_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# node --test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r3-doc-audit.log"
      node - <<'NODE' > "$log" 2>&1
const fs = require('fs')
const { execFileSync } = require('child_process')
const ui = fs.readFileSync('docs/spec/ui/ui.md', 'utf8')
const api = fs.readFileSync('docs/spec/api/api.md', 'utf8')
const NEW_COPY = '员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁'
const OLD_COPY = '员工账户不支持下单，请切换到顾客身份后使用'
const start = ui.indexOf('### 3.30 ')
const end = start === -1 ? -1 : ui.indexOf('\n### 3.31', start)
const sec330 = start === -1 ? '' : ui.slice(start, end === -1 ? undefined : end)
const pcCopy = sec330.includes(NEW_COPY) ? 1 : 0
const owner = sec330.includes('ERROR_CODE_MAP[40312]')
  && sec330.includes('services/errorMessages.js')
  && sec330.includes('ERROR_MESSAGE_MAP')
  && sec330.includes('userFacingErrorMessage') ? 1 : 0
const noOld = sec330.length > 0 && !sec330.includes(OLD_COPY) && !sec330.includes('切换到顾客身份') ? 1 : 0
let apiUnchanged = 0
if (api.includes(OLD_COPY) && api.includes('40312')) {
  try {
    const diff = execFileSync('git', ['diff', '--name-only', process.env.BASE_REF || 'origin/develop', '--', 'docs/spec/api/api.md'], { encoding: 'utf8' }).trim()
    apiUnchanged = diff === '' ? 1 : 0
  } catch (e) {
    apiUnchanged = 0
  }
}
const mobileSpec = ui.includes('请切换到顾客身份后使用')
  && ui.includes('员工账户不支持购物车')
  && ui.includes('员工账户不支持支付') ? 1 : 0
console.log(`R3_UI_SPEC_PC_COPY=${pcCopy}`)
console.log(`R3_UI_SPEC_HINT_OWNER=${owner}`)
console.log(`R3_UI_SPEC_NO_OLD_PC_COPY=${noOld}`)
console.log(`R3_API_SPEC_UNCHANGED=${apiUnchanged}`)
console.log(`R3_MOBILE_SPEC_UNCHANGED=${mobileSpec}`)
NODE
      local node_rc=$?
      info "r3 doc_audit_node_exit=$node_rc"
      local tokens_file="$WORK/r3-tokens.txt"
      grep -oE 'R3_[A-Z0-9_]+=[0-9-]+' "$log" > "$tokens_file" || true
      local tokens=(
        R3_UI_SPEC_PC_COPY
        R3_UI_SPEC_HINT_OWNER
        R3_UI_SPEC_NO_OLD_PC_COPY
        R3_API_SPEC_UNCHANGED
        R3_MOBILE_SPEC_UNCHANGED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local audit_exit=0
      [ "$node_rc" -eq 0 ] || audit_exit=1
      emit R3_DOC_AUDIT_EXIT "$audit_exit"
      expect R3_DOC_AUDIT_EXIT "$audit_exit" 0 || failed=1
      [ "$node_rc" -eq 0 ] || failed=1
      if [ "$node_rc" -ne 0 ]; then
        echo "# doc audit output tail:" >&2
        tail -n 60 "$log" >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_json="$WORK/r4-eslint.json" eslint_err="$WORK/r4-eslint.err" eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npx eslint --format json \
          src/services/errorMessages.js src/pages/InstrumentDetailUser.jsx
      ) > "$eslint_json" 2> "$eslint_err" || eslint_rc=$?
      local eslint_errors=999
      eslint_errors="$(node -e '
        const fs = require("fs");
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          let n = 0;
          for (const f of data) n += Number(f.errorCount || 0);
          console.log(n);
        } catch (e) { console.log(999); }
      ' "$eslint_json" 2>/dev/null || echo 999)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 eslint_rc=$eslint_rc errors=$eslint_errors"
      emit R4_ESLINT_ERRORS "$eslint_errors"
      emit R4_ESLINT_EXIT "$eslint_exit"
      expect R4_ESLINT_ERRORS "$eslint_errors" 0 || failed=1
      expect R4_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ] || [ "$eslint_errors" != "0" ]; then
        echo "# eslint stderr tail:" >&2
        tail -n 30 "$eslint_err" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local build_log="$WORK/r4-build.log" build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      local build_index=0
      [ -f "$PC_DIR/dist/index.html" ] && build_index=1
      info "r4 build_rc=$build_rc build_index=$build_index"
      emit R4_BUILD_EXIT "$build_exit"
      emit R4_BUILD_INDEX "$build_index"
      expect R4_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R4_BUILD_INDEX "$build_index" 1 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi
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
