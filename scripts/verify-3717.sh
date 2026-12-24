#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3717.sh — evidence runner for #3717
#   维修管理服务单状态 cancelled/pending_repair 中文标签补齐（PC + 移动端同族映射）
#
# 用法：bash scripts/verify-3717.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3717/R1-pc-status-labels-render.txt
#       Node 状态映射覆盖审计（后端 10 状态 ↔ PC/移动端三处映射 + PC 颜色 + 可证伪负例）
#       + PC MerchantRepairList 服务单列表/详情 Modal/筛选下拉 Chromium DOM 渲染
#   r2  docs/evidence/3717/R2-mobile-status-labels-render.txt
#       vitest jsdom 真实 render(MyRepairs / TechRepairSections) 断言中文标签 + 负例
#   r3  docs/evidence/3717/R3-regression-build.txt
#       Node 22: PC/mobile ESLint（no-undef）+ PC build + mobile fresh build:h5/build:weapp + wxml 探针
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3717/plan.md）。
#   * 重命令（node --test/vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3717.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3717.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3717
MOBILE_DIR="$REPO/frontend-mobile"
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
    r1) printf '%s\n' "$OUT_DIR/R1-pc-status-labels-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-status-labels-render.txt" ;;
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

      local audit_log="$WORK/r1-audit.log" audit_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/repairServiceStatusLabels-3717.test.mjs
      ) > "$audit_log" 2>&1 || audit_rc=$?
      info "r1 node_audit_rc=$audit_rc"

      local render_log="$WORK/r1-render.log" render_rc=0
      (
        cd "$REPO" || exit 2
        heavy node scripts/verify-3717-pc.mjs
      ) > "$render_log" 2>&1 || render_rc=$?

      local tokens_file="$WORK/r1-tokens.txt"
      {
        strip_ansi "$audit_log"
        strip_ansi "$render_log"
      } | grep -oE '(PC_STATUS_LABEL_AUDIT_EXIT|BACKEND_STATUSES_COVERED_PC|BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS|BACKEND_STATUSES_COVERED_MOBILE_TECH|BACKEND_STATUSES_COVERED_MOBILE_DETAIL|REQUIRED_CANCELLED_LABELS|REQUIRED_PENDING_REPAIR_LABELS|NEGATIVE_MISSING_STATUS_DETECTED|PC_STATUS_DOM_RENDER_EXIT|PC_DOM_CANCELLED_VISIBLE|PC_DOM_NO_RAW_CANCELLED|PC_DOM_FILTER_HAS_CANCELLED|PC_DOM_PENDING_REPAIR_VISIBLE|PC_DOM_OTHER_LABELS_VISIBLE|PC_STATUS_RENDER_FATAL)=[0-9-]+' > "$tokens_file" || true

      if [ "$audit_rc" -ne 0 ]; then
        echo "# node audit failure tail:" >&2
        strip_ansi "$audit_log" | tail -n 80 >&2 || true
      fi
      if [ "$render_rc" -ne 0 ]; then
        echo "# pc render failure tail:" >&2
        strip_ansi "$render_log" | tail -n 80 >&2 || true
      fi

      local tokens=(
        PC_STATUS_LABEL_AUDIT_EXIT
        BACKEND_STATUSES_COVERED_PC
        BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS
        BACKEND_STATUSES_COVERED_MOBILE_TECH
        BACKEND_STATUSES_COVERED_MOBILE_DETAIL
        REQUIRED_CANCELLED_LABELS
        REQUIRED_PENDING_REPAIR_LABELS
        NEGATIVE_MISSING_STATUS_DETECTED
        PC_STATUS_DOM_RENDER_EXIT
        PC_DOM_CANCELLED_VISIBLE
        PC_DOM_NO_RAW_CANCELLED
        PC_DOM_FILTER_HAS_CANCELLED
        PC_DOM_PENDING_REPAIR_VISIBLE
        PC_DOM_OTHER_LABELS_VISIBLE
        PC_STATUS_RENDER_FATAL
      )
      local expected=(0 1 1 1 1 1 1 1 0 1 1 1 1 1 0)
      local i=0
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${expected[$i]}" || failed=1
        i=$((i + 1))
      done
      [ "$audit_rc" = "0" ] || failed=1
      [ "$render_rc" = "0" ] || failed=1
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-status-labels-3717.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '(MOBILE_CANCELLED_LABEL_VISIBLE|MOBILE_PENDING_REPAIR_LABEL_VISIBLE|MOBILE_TECH_CANCELLED_LABEL_VISIBLE|MOBILE_NO_RAW_STATUS_KEY|MOBILE_NEGATIVE_RAW_STATUS_DETECTED)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        MOBILE_CANCELLED_LABEL_VISIBLE
        MOBILE_PENDING_REPAIR_LABEL_VISIBLE
        MOBILE_TECH_CANCELLED_LABEL_VISIBLE
        MOBILE_NO_RAW_STATUS_KEY
        MOBILE_NEGATIVE_RAW_STATUS_DETECTED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit MOBILE_STATUS_TEST_EXIT "$exit_token"
      expect MOBILE_STATUS_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local pc_eslint_log="$WORK/r3-pc-eslint.log" pc_eslint_json="$WORK/r3-pc-eslint.json" pc_eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$pc_eslint_json" \
          src/pages/admin/repair/MerchantRepairList.jsx
      ) > "$pc_eslint_log" 2>&1 || pc_eslint_rc=$?
      local pc_no_undef=0
      pc_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$pc_eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local pc_eslint_exit=0
      [ "$pc_eslint_rc" -eq 0 ] || pc_eslint_exit=1
      info "r3 pc_eslint_rc=$pc_eslint_rc no_undef=$pc_no_undef"
      emit PC_ESLINT_EXIT "$pc_eslint_exit"
      emit PC_ESLINT_UNDEF "$pc_no_undef"
      expect PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1
      expect PC_ESLINT_UNDEF "$pc_no_undef" 0 || failed=1
      if [ "$pc_eslint_rc" -ne 0 ]; then
        echo "# pc eslint output tail:" >&2
        tail -n 30 "$pc_eslint_log" >&2 || true
      fi

      rm -rf "$PC_DIR/dist"
      local pc_build_log="$WORK/r3-pc-build.log" pc_build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      local pc_build_exit=0
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      info "r3 pc_build_rc=$pc_build_rc"
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then
        echo "# pc build failure tail:" >&2
        tail -n 40 "$pc_build_log" >&2 || true
      fi

      local mobile_eslint_log="$WORK/r3-mobile-eslint.log" mobile_eslint_json="$WORK/r3-mobile-eslint.json" mobile_eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$mobile_eslint_json" \
          src/pages/MyRepairs.jsx src/components/TechRepairSections.jsx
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
