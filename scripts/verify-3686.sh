#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3686.sh — evidence runner for #3686
#   [Bug][PC] 网点管理员进入人员管理仍无条件请求商户审批 pending-count（40305）
#
# 用法：bash scripts/verify-3686.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3686/R1-pc-pending-count-render.txt
#       Node 22 scripts/verify-3686-pc.mjs：真实 Chromium DOM 渲染 StaffManagement，
#       按角色记录 fetch 调用次数/徽标合计/入口可见/runtime errors + naive 无门控负例
#   r2  docs/evidence/3686/R2-static-gate.txt
#       Node 22 node --test tests/staffPendingCountGate-3686.test.mjs：
#       角色真值表 + 源码静态门控/依赖断言 + 旧无门控形态负例
#   r3  docs/evidence/3686/R3-regression-build.txt
#       Node 22：ESLint StaffManagement.jsx no-undef=0 + 定向回归测试 +
#       fresh frontend-pc build
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3686/plan.md）。
#   * 重命令（node --test/eslint/build）经 heavy-run.sh --scope host 单条持锁。
#   * Node 22 / Chromium 缺失 exit 2 判 FAIL，不得 PASS/SKIP。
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
      echo "usage: bash scripts/verify-3686.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3686.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3686
PC_DIR="$REPO/frontend-pc"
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

tok() { # tok <log> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-MISSING}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-pc-pending-count-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-static-gate.txt" ;;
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

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r1-render.log" rc=0
      (
        cd "$REPO" || exit 2
        heavy node scripts/verify-3686-pc.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r1 render_rc=$rc"
      local tokens=(
        PC_PENDING_RENDER_EXIT
        UI_SITE_ADMIN_INVITES_CALLS
        UI_SITE_ADMIN_TRANSFER_CALLS
        UI_SITE_ADMIN_ENTRY_VISIBLE
        UI_SITE_ADMIN_RUNTIME_ERRORS
        UI_SITE_MEMBER_PENDING_CALLS
        UI_SYSTEM_ADMIN_PENDING_CALLS
        UI_MERCHANT_INVITES_CALLS
        UI_MERCHANT_TRANSFER_CALLS
        UI_MERCHANT_ENTRY_VISIBLE
        UI_MERCHANT_BADGE_TOTAL
        UI_MERCHANT_UNCACHED_INVITES_CALLS
        UI_MERCHANT_UNCACHED_TRANSFER_CALLS
        NEGATIVE_UNGUARDED_PENDING_CALLS
      )
      local expected=(0 0 0 0 0 0 0 1 1 1 5 1 1 2)
      local i=0 t v
      for t in "${tokens[@]}"; do
        v="$(tok "$log" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" "${expected[$i]}" || failed=1
        i=$((i + 1))
      done
      if [ "$rc" -ne 0 ]; then
        failed=1
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r2-node.log" rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/staffPendingCountGate-3686.test.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r2 node_test_rc=$rc"
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit PC_STATIC_TEST_EXIT "$exit_token"
      expect PC_STATIC_TEST_EXIT "$exit_token" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        failed=1
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      local tokens=(
        GATE_SITE_ADMIN
        GATE_SITE_MEMBER
        GATE_MERCHANT_ADMIN
        GATE_SYSTEM_ADMIN
        GATE_PLATFORM_STAFF
        STATIC_PENDING_TOTAL
        STATIC_GUARDED_TOTAL
        STATIC_EFFECT_DEPS_OK
        STATIC_NEGATIVE_OLD_GATE_RED
      )
      local expected=(0 0 1 0 0 2 2 1 1)
      local i=0 t v
      for t in "${tokens[@]}"; do
        v="$(tok "$log" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" "${expected[$i]}" || failed=1
        i=$((i + 1))
      done
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json" eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/StaffManagement.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit PC_ESLINT_EXIT "$eslint_exit"
      emit PC_ESLINT_UNDEF "$no_undef"
      expect PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect PC_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        strip_ansi "$eslint_log" | tail -n 30 >&2 || true
      fi

      local reg_log="$WORK/r3-regression.log" reg_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test \
          src/utils/staffMembersView.test.js \
          src/utils/businessRole.test.js \
          tests/siteMemberEntry.test.mjs \
          tests/siteMemberIA-3492.test.mjs \
          tests/staffPendingCountGate-3686.test.mjs
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 regression_rc=$reg_rc"
      emit PC_REGRESSION_EXIT "$reg_exit"
      expect PC_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        strip_ansi "$reg_log" | tail -n 100 >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local build_log="$WORK/r3-build.log" build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r3 build_rc=$build_rc"
      emit PC_BUILD_EXIT "$build_exit"
      expect PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        strip_ansi "$build_log" | tail -n 40 >&2 || true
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
