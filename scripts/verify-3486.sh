#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3486.sh — evidence runner for #3486
#   实名认证状态面板/核身页 UX 修复（后端驳回原因同源派生 + 前端状态化渲染）
#
# 用法：bash scripts/verify-3486.sh <r1|...|r8> [<row> ...]
#   r1 docs/evidence/3486/R1-backend-reason.txt       五态+驳回原因同源派生（排除 second_doc）
#   r2 docs/evidence/3486/R2-users-me-endpoint.txt    GET /api/users/me 返回 id_verify_reject_reason
#   r3 docs/evidence/3486/R3-offline-copy-layout.txt  断网文案/重试分行/重试恢复（weapp+H5）
#   r4 docs/evidence/3486/R4-faceverify-states.txt    待审核/已拒绝/已上传状态展示与入口
#   r5 docs/evidence/3486/R5-editprofile-panel.txt    编辑资料实名面板置灰/刷新/状态区分
#   r6 docs/evidence/3486/R6-docs.txt                 Core 文档与用例文档口径同步
#   r7 docs/evidence/3486/R7-flip-3160.txt            翻转既有断言 + #3160 核身页回归
#   r8 docs/evidence/3486/R8-build-lint.txt           go build ./... + 定向 ESLint no-undef=0
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是 docs/evidence/3486/plan.md 的 ## Evidence Contract）。
#   * FIX_REF 可在 fix 提交后 pin 为不可变 commit（默认 HEAD）。
#   * 重命令（go test/build / vitest / eslint）经 heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 go test ./... / npm run smoke / npm run build:weapp（全量由批次 gate 承担）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3486.sh <r1..r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3486.sh <r1..r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3486
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Test DB env (same defaults as other repo evidence runners; fresh worktrees
# have no untracked backend/.env, so the handlers test DB must be explicit).
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true (#2454/#3125).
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

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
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

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

run_vitest_row() { # <row> <test-file> <filter> <title> <token>...
  local row="$1" test_file="$2" filter="$3" title="$4"
  shift 4
  verify_lib_provenance "$ISSUE" || return 2
  echo "# $title"
  local log="$WORK/vitest-$row.log" rc t
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    for t in "$@"; do emit "$t" 0; done
    verify_lib_finish "$ISSUE"
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "scripts/page-smoke/$test_file" -t "$filter"
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E "^(Tests |Test Files |not ok|FAIL)" "$log.clean" | tail -40
  if [ "$rc" -ne 0 ]; then
    echo "VITEST_EXIT=$rc"
    tail -30 "$log.clean" | sed 's/^/# vitest: /'
  fi
  for t in "$@"; do
    emit "$t" "$(log_token "$t" "$log.clean" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3486 R1：后端五态+驳回原因同源派生（rejected 原样原因 / second_doc 排除 / pending 无原因 / 最新胜出 / verified 无原因）"
  local log="$WORK/go-r1.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestDeriveIdVerifyStatusAndReason_3486' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -E '^(ok |FAIL|--- FAIL)' "$log" | tail -20 || true
  if [ "$rc" -ne 0 ]; then
    echo "GO_TEST_EXIT=$rc"
    tail -30 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in D1_REJECTED_REASON D2_SECOND_DOC_EXCLUDED D3_PENDING_NO_REASON D4_LATEST_WINS D5_VERIFIED_NO_REASON; do
    emit "$t" "$(log_token "$t" "$log" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3486 R2：GET /api/users/me 返回 id_verify_reject_reason（仅 rejected 非空，second_doc 不泄漏）"
  local log="$WORK/go-r2.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestGetCurrentUser_IdVerifyRejectReason_3486' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -E '^(ok |FAIL|--- FAIL)' "$log" | tail -20 || true
  if [ "$rc" -ne 0 ]; then
    echo "GO_TEST_EXIT=$rc"
    tail -30 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in U1_REJECTED_STATUS U2_REJECT_REASON_PRESENT U3_SECOND_DOC_NO_REASON U4_PENDING_NO_REASON; do
    emit "$t" "$(log_token "$t" "$log" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r3() {
  run_vitest_row r3 face-verify-ux-3486.test.jsx "R3 FaceVerify" \
    "# #3486 R3：核身页断网文案「加载失败，请稍后重试」+ 重试入口分行 + 重试恢复（weapp+H5）" \
    LF1_NEW_COPY LF2_OLD_COPY_ABSENT LF3_RETRY_SEPARATE LF4_RETRY_RECOVERS
}

row_r4() {
  run_vitest_row r4 face-verify-ux-3486.test.jsx "R4 FaceVerify" \
    "# #3486 R4：核身页 rejected 驳回原因+重新发起控件 / pending 待审核无误导 / uploaded 无误报（weapp+H5）" \
    FS1_REJECTED_REASON FS2_REJECTED_ENTRY FS3_PENDING_COPY FS4_PENDING_NO_REJECT FS5_UPLOADED_NO_REJECT
}

row_r5() {
  run_vitest_row r5 face-verify-ux-3486.test.jsx "R5 EditProfile" \
    "# #3486 R5：编辑资料缺正反面置灰无自指按钮 / 上传后刷新 / rejected 原因+CTA / pending 与拒绝区分" \
    EP1_MISSING_NO_CTA EP2_NO_SELF_UPLOAD_BTN EP3_CTA_AFTER_PAIR EP4_UPLOAD_REFRESH EP5_REJECT_REASON EP6_PENDING_DISTINCT
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3486 R6：Core 文档（ui.md / api.md）与用例文档（cases/id-photos.md）口径同步 + #3160 追溯兼容"
  local ui="docs/spec/ui/ui.md" api="docs/spec/api/api.md" cases="docs/cases/id-photos.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local doc_ui doc_api doc_cases doc_compat
  doc_ui="$(has_all "$ui" '#3486' '上传身份证正反面后开启实名认证' '⏳ 实名认证待审核' '驳回原因：' '加载失败，请稍后重试' '文案与重试入口分行')"
  doc_api="$(has_all "$api" 'id_verify_reject_reason' 'deriveIdVerifyStatusAndReason' 'second_doc')"
  doc_cases="$(has_all "$cases" '#3486' '上传身份证正反面后开启实名认证' '驳回原因：' '加载失败，请稍后重试' 'id_verify_reject_reason')"
  doc_compat="$(has_all "$ui" '加载失败，请重试' '状态加载失败（#3160）')"
  emit DOC_UI_3486 "$doc_ui"
  emit DOC_API_3486 "$doc_api"
  emit DOC_CASES_3486 "$doc_cases"
  emit DOC_UI_3160_COMPAT "$doc_compat"
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3486 R7：翻转 #3160 断网文案断言（新文案出现/旧文案消失）+ 整文件回归"
  local log="$WORK/vitest-r7.log" rc
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit F1_NEW_MSG_PRESENT 0
    emit F2_OLD_MSG_ABSENT 0
    emit F3_SUITE_PASS 0
    verify_lib_finish "$ISSUE"
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/id-photo-flow-3160.test.jsx
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^(WEAPP_(FAIL_MSG_PRESENT|OLD_MSG_ABSENT)|H5_(FAIL_MSG_PRESENT|OLD_MSG_ABSENT)|Tests |Test Files |not ok|FAIL)' "$log.clean" | tail -30
  if [ "$rc" -ne 0 ]; then
    echo "VITEST_EXIT=$rc"
    tail -30 "$log.clean" | sed 's/^/# vitest: /'
  fi
  local wa wa_old h5 h5_old f1 f2 f3
  wa="$(log_token WEAPP_FAIL_MSG_PRESENT "$log.clean" 0)"
  wa_old="$(log_token WEAPP_OLD_MSG_ABSENT "$log.clean" 0)"
  h5="$(log_token H5_FAIL_MSG_PRESENT "$log.clean" 0)"
  h5_old="$(log_token H5_OLD_MSG_ABSENT "$log.clean" 0)"
  f1=0
  if [ "$wa" = "1" ] && [ "$h5" = "1" ]; then f1=1; fi
  f2=0
  if [ "$wa_old" = "1" ] && [ "$h5_old" = "1" ]; then f2=1; fi
  f3=0
  if [ "$rc" -eq 0 ]; then f3=1; fi
  emit F1_NEW_MSG_PRESENT "$f1"
  emit F2_OLD_MSG_ABSENT "$f2"
  emit F3_SUITE_PASS "$f3"
  verify_lib_finish "$ISSUE"
}

row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3486 R8：后端 go build ./... + 变更前端文件定向 ESLint（no-undef=0）"
  local go_build_exit=2 eslint_exit=2 no_undef=999
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/go-build.log" 2>&1
  go_build_exit=$?
  if [ "$go_build_exit" -ne 0 ]; then
    tail -30 "$WORK/go-build.log" | sed 's/^/# go-build: /'
  fi
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    local files_list=(
      src/pages/FaceVerify.jsx
      src/pages-weapp/profile/edit/EditProfile.jsx
    )
    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/eslint "${files_list[@]}" -f json
    ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    eslint_exit=$?
    if [ -s "$WORK/eslint.json" ]; then
      no_undef="$(node -e 'const fs=require("fs"); const raw=fs.readFileSync(process.argv[1],"utf8"); try { const r=JSON.parse(raw); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/eslint.json")"
    else
      cat "$WORK/eslint.err" | sed 's/^/# eslint: /'
    fi
    [ -n "$no_undef" ] || no_undef=999
  fi
  emit GO_BUILD_EXIT "$go_build_exit"
  emit ESLINT_UNDEF "$no_undef"
  emit ESLINT_EXIT "$eslint_exit"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-backend-reason.txt" ;;
    r2) artifact="$OUT_DIR/R2-users-me-endpoint.txt" ;;
    r3) artifact="$OUT_DIR/R3-offline-copy-layout.txt" ;;
    r4) artifact="$OUT_DIR/R4-faceverify-states.txt" ;;
    r5) artifact="$OUT_DIR/R5-editprofile-panel.txt" ;;
    r6) artifact="$OUT_DIR/R6-docs.txt" ;;
    r7) artifact="$OUT_DIR/R7-flip-3160.txt" ;;
    r8) artifact="$OUT_DIR/R8-build-lint.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
      r6) row_r6 ;;
      r7) row_r7 ;;
      r8) row_r8 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
