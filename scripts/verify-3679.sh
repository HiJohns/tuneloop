#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3679.sh — evidence runner for #3679
#   个人中心维修入口携带目标 group + 工作台初始分组
#
# 用法：bash scripts/verify-3679.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3679/R1-profile-repair-group-render.txt
#       vitest render: H5/weapp Profile 入口 URL + MyRepairs 选组 + 无/非法 group 回退 +
#       用户手动点选后刷新不被覆盖 + 可证伪旧首个非空负例
#   r2  docs/evidence/3679/R2-mobile-regression-builds.txt
#       Node 22: ESLint（变更源文件）+ 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针
#   r3  docs/evidence/3679/R3-docs-sync.txt
#       docs/spec/ui/ui.md + docs/cases/repair-service.md + docs/cases/navigation.md 静态契约断言
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3679/plan.md）。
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
    r1|r2|r3) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3); shift ;;
    *)
      echo "usage: bash scripts/verify-3679.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3679.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3679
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
    r1) printf '%s\n' "$OUT_DIR/R1-profile-repair-group-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-regression-builds.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-docs-sync.txt" ;;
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
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! ensure_frontend_deps; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r1-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/profile-repair-group-3679.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r1 vitest_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(PROFILE_H5|PROFILE_WEAPP|MYREPAIRS|NEGATIVE|NO_GROUP|INVALID_GROUP|MANUAL_PICK)_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        PROFILE_H5_GROUP_PENDING_QUOTE PROFILE_H5_GROUP_WORKING PROFILE_H5_GROUP_DONE
        PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE
        PROFILE_WEAPP_GROUP_PENDING_QUOTE PROFILE_WEAPP_GROUP_WORKING PROFILE_WEAPP_GROUP_DONE
        PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE
        MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED MYREPAIRS_GROUP_WORKING_SELECTED MYREPAIRS_GROUP_DONE_SELECTED
        NEGATIVE_OLD_FIRST_NONEMPTY NO_GROUP_FIRST_NONEMPTY_PRESERVED
        INVALID_GROUP_FALLBACK_FIRST_NONEMPTY MANUAL_PICK_NOT_OVERRIDDEN
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit GROUP_RENDER_TEST_EXIT "$exit_token"
      expect GROUP_RENDER_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r2-eslint.log" eslint_json="$WORK/r2-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/Profile.jsx src/pages-weapp/Profile.jsx src/pages/MyRepairs.jsx src/components/TechRepairSections.jsx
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
      info "r2 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local regression_files=(
        scripts/page-smoke/profile-repair-group-3679.test.jsx
        scripts/page-smoke/repair-visibility-3656.test.jsx
        scripts/page-smoke/repair-merchant-tech-3613.test.jsx
        scripts/page-smoke/repair-service-complete-photo-3673.test.jsx
        scripts/page-smoke/invite-merge-badge-3087.test.jsx
        scripts/page-smoke/weapp-profile-badge-3087.test.jsx
      )
      local vitest_log="$WORK/r2-vitest.log" vitest_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${regression_files[@]}"
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      [ "$vitest_rc" -eq 0 ] || vitest_exit=1
      info "r2 vitest_rc=$vitest_rc"
      emit MOBILE_REGRESSION_EXIT "$vitest_exit"
      expect MOBILE_REGRESSION_EXIT "$vitest_exit" 0 || failed=1
      if [ "$vitest_rc" -ne 0 ]; then
        echo "# regression vitest failure tail:" >&2
        strip_ansi "$vitest_log" | tail -n 80 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r2-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r2 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r2-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r2 build:weapp rc=$weapp_rc"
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
      info "r2 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r3)
      local failed=0
      local ui_doc="docs/spec/ui/ui.md"
      local case_doc="docs/cases/repair-service.md"
      local nav_doc="docs/cases/navigation.md"

      local ui_groups=0
      if grep -q 'group=pending_quote' "$ui_doc" && grep -q 'group=working' "$ui_doc" && grep -q 'group=done' "$ui_doc"; then
        ui_groups=1
      fi
      local ui_myrepairs=0
      if grep -q '初始分组' "$ui_doc" && grep -q '首个非空' "$ui_doc" && grep -q 'group=<key>' "$ui_doc"; then
        ui_myrepairs=1
      fi
      local case_workbench=0
      if grep -q 'group=pending_quote' "$case_doc" && grep -q 'group=working' "$case_doc" && grep -q 'group=done' "$case_doc" \
        && grep -q '初始分组' "$case_doc" && grep -q '首个非空' "$case_doc" && grep -q 'pending_quote' "$case_doc"; then
        case_workbench=1
      fi
      local nav_groups=0
      if grep -q 'group=pending_quote' "$nav_doc" && grep -q 'group=working' "$nav_doc" && grep -q 'group=done' "$nav_doc"; then
        nav_groups=1
      fi

      emit DOC_UI_PROFILE_GROUPS "$ui_groups"
      emit DOC_UI_MYREPAIRS_GROUP "$ui_myrepairs"
      emit DOC_CASE_WORKBENCH_GROUP "$case_workbench"
      emit DOC_NAV_PROFILE_GROUPS "$nav_groups"
      expect DOC_UI_PROFILE_GROUPS "$ui_groups" 1 || failed=1
      expect DOC_UI_MYREPAIRS_GROUP "$ui_myrepairs" 1 || failed=1
      expect DOC_CASE_WORKBENCH_GROUP "$case_workbench" 1 || failed=1
      expect DOC_NAV_PROFILE_GROUPS "$nav_groups" 1 || failed=1

      local docs_exit=0
      [ "$failed" -eq 0 ] || docs_exit=1
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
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
