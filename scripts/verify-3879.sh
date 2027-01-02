#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3879.sh — evidence runner for #3879
#   H5 人脸核身提交/返回在 /profile/edit 与 /face-verify 间的 history 栈修复
#
# 用法：bash scripts/verify-3879.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3879/R1-h5-history-submit.txt      H5 提交成功真实 history 栈
#   r2  docs/evidence/3879/R2-h5-history-back.txt        H5 返回/直达/离开 replace 语义
#   r3  docs/evidence/3879/R3-weapp-regression.txt       weapp 导航回归 + 既有 FaceVerify smoke
#   r4  docs/evidence/3879/R4-build-lint.txt             ESLint + fresh H5/weapp build + wxml 探针 + 既有 smoke
#   r5  docs/evidence/3879/R5-docs-sync.txt              ui.md / id-photos.md 文档同步静态审计
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#   token 唯一源 = docs/evidence/3879/plan.md 的 ## Evidence Contract）。
#   重命令（vitest / eslint / build）经 heavy-run.sh（host 锁只覆盖单条命令）。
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
      echo "usage: bash scripts/verify-3879.sh <r1..r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3879.sh <r1..r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3879
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# 只把产品代码改动算 dirty；重生成 docs/evidence/<N>/ 与 tmp/ 不翻转 dirty。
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

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$v" ]; then printf '0\n'; else printf '%s\n' "$v"; fi
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-h5-history-submit.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-h5-history-back.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-weapp-regression.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-build-lint.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-sync.txt" ;;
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

run_vitest_file() {
  local test_file="$1" pattern="$2" log="$3"
  local rc=0
  if [ -n "$pattern" ]; then
    (
      cd "$MOBILE_DIR" || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        "scripts/page-smoke/$test_file" -t "$pattern"
    ) > "$log" 2>&1 || rc=$?
  else
    (
      cd "$MOBILE_DIR" || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        "scripts/page-smoke/$test_file"
    ) > "$log" 2>&1 || rc=$?
  fi
  return "$rc"
}

EXISTING_FACE_SMOKES=(
  scripts/page-smoke/face-verify-exit-click-3573.test.jsx
  scripts/page-smoke/face-verify-exit-3006.test.jsx
  scripts/page-smoke/face-verify-resume-3491.test.jsx
  scripts/page-smoke/face-verify-ux-3486.test.jsx
)

run_existing_face_smokes() {
  local log="$1"
  local rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      "${EXISTING_FACE_SMOKES[@]}"
  ) > "$log" 2>&1 || rc=$?
  return "$rc"
}

row_r1() {
  local failed=0 rc=0 log="$WORK/r1-vitest.log"
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  if ! node22_env >/dev/null; then return 2; fi
  info "r1: H5 提交成功真实 history 栈（BrowserRouter + jsdom window.history）"
  run_vitest_file "face-verify-history-3879.test.jsx" "R1 " "$log" || rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^(Tests |Test Files |not ok|FAIL )' "$log.clean" | tail -40
  if [ "$rc" -ne 0 ]; then
    tail -60 "$log.clean" | sed 's/^/# vitest: /'
  fi
  local t
  for t in H5_STACK_SUBMIT_LANDED H5_STACK_SUBMIT_PATH_EDIT H5_STACK_BACK1_NOT_FACE H5_STACK_BACK2_PROFILE H5_STACK_NO_LOOP; do
    local v; v="$(tok "$log.clean" "$t")"
    emit "$t" "$v"
    expect "$t" "$v" 1 || failed=1
  done
  local r1_exit=0
  [ "$rc" -eq 0 ] || r1_exit="$rc"
  emit H5_STACK_R1_EXIT "$r1_exit"
  expect H5_STACK_R1_EXIT "$r1_exit" 0 || failed=1
  return "$failed"
}

row_r2() {
  local failed=0 rc=0 log="$WORK/r2-vitest.log"
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  if ! node22_env >/dev/null; then return 2; fi
  info "r2: H5 返回/直接访问/去上传证件照/逃生入口 replace 语义"
  run_vitest_file "face-verify-history-3879.test.jsx" "R2 " "$log" || rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^(Tests |Test Files |not ok|FAIL )' "$log.clean" | tail -40
  if [ "$rc" -ne 0 ]; then
    tail -60 "$log.clean" | sed 's/^/# vitest: /'
  fi
  local t
  for t in H5_DIRECT_OPEN_FALLBACK_EDIT H5_DIRECT_OPEN_REPLACE_NO_PUSH H5_BACK_PARENT_RETURNS_EDIT H5_UPLOAD_ID_REPLACE_CLEARS_FACE H5_ESCAPE_PROFILE_REPLACE_CLEARS_FACE; do
    local v; v="$(tok "$log.clean" "$t")"
    emit "$t" "$v"
    expect "$t" "$v" 1 || failed=1
  done
  local r2_exit=0
  [ "$rc" -eq 0 ] || r2_exit="$rc"
  emit H5_STACK_R2_EXIT "$r2_exit"
  expect H5_STACK_R2_EXIT "$r2_exit" 0 || failed=1
  return "$failed"
}

row_r3() {
  local failed=0 rc=0 existing_rc=0 log="$WORK/r3-vitest.log" existing_log="$WORK/r3-existing.log"
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  if ! node22_env >/dev/null; then return 2; fi
  info "r3: weapp 既有导航语义不回归 + 既有 FaceVerify smoke 回归"
  run_vitest_file "face-verify-history-3879.test.jsx" "R3 " "$log" || rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^(Tests |Test Files |not ok|FAIL )' "$log.clean" | tail -40
  if [ "$rc" -ne 0 ]; then
    tail -60 "$log.clean" | sed 's/^/# vitest: /'
  fi
  local t
  for t in WEAPP_BACK_STACK_NAVIGATE_BACK WEAPP_BACK_EMPTY_RELAUNCH WEAPP_UPLOAD_ID_NAVIGATE_TO WEAPP_ESCAPE_SWITCH_TAB; do
    local v; v="$(tok "$log.clean" "$t")"
    emit "$t" "$v"
    expect "$t" "$v" 1 || failed=1
  done
  run_existing_face_smokes "$existing_log" || existing_rc=$?
  strip_ansi "$existing_log" > "$existing_log.clean"
  if [ "$existing_rc" -eq 0 ]; then
    emit WEAPP_EXISTING_FACE_SMOKE 1
    expect WEAPP_EXISTING_FACE_SMOKE 1 1 || failed=1
  else
    emit WEAPP_EXISTING_FACE_SMOKE 0
    expect WEAPP_EXISTING_FACE_SMOKE 0 1 || failed=1
    tail -60 "$existing_log.clean" | sed 's/^/# existing: /'
  fi
  local r3_exit=0
  if [ "$rc" -ne 0 ] || [ "$existing_rc" -ne 0 ]; then r3_exit=1; fi
  emit R3_VITEST_EXIT "$r3_exit"
  expect R3_VITEST_EXIT "$r3_exit" 0 || failed=1
  return "$failed"
}

row_r4() {
  local failed=0
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  if ! node22_env >/dev/null; then return 2; fi
  info "r4: ESLint(no-undef=0) + fresh H5/weapp build + wxml 原生 HTML 探针 + 既有 FaceVerify smoke"

  local eslint_exit=2 no_undef=999
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/eslint \
      src/pages/FaceVerify.jsx \
      scripts/page-smoke/face-verify-history-3879.test.jsx -f json
  ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
  eslint_exit=$?
  if [ -s "$WORK/eslint.json" ]; then
    no_undef="$(node -e 'const fs=require("fs"); const raw=fs.readFileSync(process.argv[1],"utf8"); try { const r=JSON.parse(raw); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/eslint.json")"
  else
    sed 's/^/# eslint: /' "$WORK/eslint.err"
  fi
  [ -n "$no_undef" ] || no_undef=999
  emit ESLINT_EXIT "$eslint_exit"
  expect ESLINT_EXIT "$eslint_exit" 0 || failed=1
  emit ESLINT_NO_UNDEF "$no_undef"
  expect ESLINT_NO_UNDEF "$no_undef" 0 || failed=1

  local h5_exit=2 weapp_exit=2
  rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
  (
    cd "$MOBILE_DIR" || exit 2
    heavy npm run build:h5
  ) > "$WORK/h5-build.log" 2>&1
  h5_exit=$?
  if [ "$h5_exit" -ne 0 ]; then tail -40 "$WORK/h5-build.log" | sed 's/^/# h5-build: /'; fi
  emit BUILD_H5_EXIT "$h5_exit"
  expect BUILD_H5_EXIT "$h5_exit" 0 || failed=1

  (
    cd "$MOBILE_DIR" || exit 2
    heavy npm run build:weapp
  ) > "$WORK/weapp-build.log" 2>&1
  weapp_exit=$?
  if [ "$weapp_exit" -ne 0 ]; then tail -40 "$WORK/weapp-build.log" | sed 's/^/# weapp-build: /'; fi
  emit BUILD_WEAPP_EXIT "$weapp_exit"
  expect BUILD_WEAPP_EXIT "$weapp_exit" 0 || failed=1

  local raw_html=999
  if [ -d "$MOBILE_DIR/dist-weapp" ]; then
    raw_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
    [ -n "$raw_html" ] || raw_html=0
  fi
  emit WXML_NATIVE_TAGS "$raw_html"
  expect WXML_NATIVE_TAGS "$raw_html" 0 || failed=1

  local smoke_rc=0
  run_existing_face_smokes "$WORK/r4-existing.log" || smoke_rc=$?
  strip_ansi "$WORK/r4-existing.log" > "$WORK/r4-existing.log.clean"
  local smoke_pass=0
  if [ "$smoke_rc" -eq 0 ]; then smoke_pass=1; else tail -60 "$WORK/r4-existing.log.clean" | sed 's/^/# existing-smoke: /'; fi
  emit EXISTING_PAGE_SMOKE_PASS "$smoke_pass"
  expect EXISTING_PAGE_SMOKE_PASS "$smoke_pass" 1 || failed=1

  local r4_exit=0
  [ "$failed" -eq 0 ] || r4_exit=1
  emit R4_EXIT "$r4_exit"
  expect R4_EXIT "$r4_exit" 0 || failed=1
  return "$failed"
}

row_r5() {
  local failed=0
  info "r5: 核心文档 ui.md 与用例 id-photos.md 同步（静态审计）"
  local ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0\n'; return 0; fi
    done
    printf '1\n'
  }
  local doc_ui_history doc_ui_replace doc_cases
  doc_ui_history="$(has_all "$ui" '#3879' 'window.history.state.idx > 0' 'navigate(-1)' 'replace: true' '/face-verify')"
  doc_ui_replace="$(has_all "$ui" '#3879' 'goUploadId' '/profile/edit?section=id-photo' 'goToProfile' '/profile' 'replace' 'weapp' 'navigateBack')"
  doc_cases="$(has_all "$cases" '#3879' '/profile/edit' '/face-verify' '提交成功' '不再回到 `/face-verify`' 'weapp' 'navigateBack')"
  emit DOC_UI_H5_HISTORY_BACK "$doc_ui_history"
  expect DOC_UI_H5_HISTORY_BACK "$doc_ui_history" 1 || failed=1
  emit DOC_UI_H5_REPLACE_SEMANTICS "$doc_ui_replace"
  expect DOC_UI_H5_REPLACE_SEMANTICS "$doc_ui_replace" 1 || failed=1
  emit DOC_CASES_H5_STACK "$doc_cases"
  expect DOC_CASES_H5_STACK "$doc_cases" 1 || failed=1
  local docs_exit=0
  [ "$failed" -eq 0 ] || docs_exit=1
  emit DOCS_SYNC_EXIT "$docs_exit"
  expect DOCS_SYNC_EXIT "$docs_exit" 0 || failed=1
  return "$failed"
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
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
    esac
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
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
