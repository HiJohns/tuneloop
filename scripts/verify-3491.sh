#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3491.sh — evidence runner for #3491
#   人脸采样上传可离开/取消/恢复 + 状态接口 has_image/has_video + H5 部分失败显式重试
#
# 用法：bash scripts/verify-3491.sh <r1|...|r8> [<row> ...]
#   r1 docs/evidence/3491/R1-status-assets.txt        状态接口批次素材完整度 + append 恢复（Go）
#   r2 docs/evidence/3491/R2-weapp-leave-cancel.txt   weapp 上传中可离开文案 + 取消中止 + marker
#   r3 docs/evidence/3491/R3-weapp-return-resume.txt  weapp 返回重查恢复面板 + 续传 append + has_video 无面板
#   r4 docs/evidence/3491/R4-h5-cancel-partial-retry.txt H5 取消 abort + video_saved=false 持久重试
#   r5 docs/evidence/3491/R5-status-query-failure.txt 批次状态查询失败/缺字段显式重试
#   r6 docs/evidence/3491/R6-docs.txt                 Core 文档与平台差异/用例文档同步
#   r7 docs/evidence/3491/R7-regression.txt           既有核身/证件照 page-smoke + TestFaceCapture 回归
#   r8 docs/evidence/3491/R8-build-lint.txt           go build ./... + 变更前端文件 ESLint
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是 docs/evidence/3491/plan.md 的 ## Evidence Contract）。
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
      echo "usage: bash scripts/verify-3491.sh <r1..r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3491.sh <r1..r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3491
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
  grep -E "^(Tests |Test Files |not ok|FAIL )" "$log.clean" | tail -40
  if [ "$rc" -ne 0 ]; then
    echo "VITEST_EXIT=$rc"
    tail -40 "$log.clean" | sed 's/^/# vitest: /'
  fi
  for t in "$@"; do
    emit "$t" "$(log_token "$t" "$log.clean" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3491 R1：GET /user/face-capture/status latest_batch.has_image/has_video + POST append video（同 batch、重试不重复 asset）"
  local log="$WORK/go-r1.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestFaceCaptureStatusAssets_3491' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -E '^(ok |FAIL|--- FAIL)' "$log" | tail -20 || true
  if [ "$rc" -ne 0 ]; then
    echo "GO_TEST_EXIT=$rc"
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in A1_IMAGE_ONLY_FLAGS A2_APPEND_VIDEO_FLAG A3_APPEND_SAME_BATCH A4_RETRY_NO_DUP_ASSET; do
    emit "$t" "$(log_token "$t" "$log" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r2() {
  run_vitest_row r2 face-verify-resume-3491.test.jsx "R2 weapp" \
    "# #3491 R2：weapp 上传中可离开文案 + 无旧停留文案 + 取消控件 + 取消 abort/保留 marker/返回" \
    W1_LEAVE_SAFE_COPY W2_OLD_STAY_COPY_ABSENT W3_CANCEL_CONTROL W4_CANCEL_ABORT_MARK
}

row_r3() {
  run_vitest_row r3 face-verify-resume-3491.test.jsx "R3 weapp" \
    "# #3491 R3：weapp 返回恢复面板 + 续传 append batch_id + 完成清 marker + has_video=true 不显示恢复面板" \
    R1_RESUME_PANEL R2_RESUME_APPEND_BATCH R3_RESUME_COMPLETES R4_MARKER_CLEARED R5_VIDEO_PRESENT_NO_RESUME
}

row_r4() {
  run_vitest_row r4 face-verify-resume-3491.test.jsx "R4 H5" \
    "# #3491 R4：H5 离开安全文案 + 取消 abort/反馈 + video_saved=false 持久非静默 + 重试 append batch_id" \
    H1_LEAVE_SAFE_COPY H2_CANCEL_ABORTS H3_CANCEL_FEEDBACK H4_PARTIAL_NOT_SILENT H5_RETRY_APPEND
}

row_r5() {
  run_vitest_row r5 face-verify-resume-3491.test.jsx "R5 返回时批次状态查询失败" \
    "# #3491 R5：批次状态查询失败显式提示 + 重试恢复恢复面板 + 缺字段按查询失败拒绝" \
    Q1_STATUS_QUERY_FAIL_VISIBLE Q2_STATUS_QUERY_RETRY_RECOVERS Q3_INVALID_FLAGS_REJECTED
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3491 R6：Core 文档（api.md / ui.md）与用例（id-photos.md / h5-weapp-differences.md）口径同步"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md" diff="docs/cases/h5-weapp-differences.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local doc_api doc_ui doc_cases doc_diff
  doc_api="$(has_all "$api" '#3491' 'has_image' 'has_video' 'media_assets' '查询人脸采集素材状态失败' '追加模式')"
  doc_ui="$(has_all "$ui" '#3491' '可离开本页' '取消上传并返回' '取消上传' '已取消上传，可重试' '实名认证上传未完成' '继续上传视频' '重新采集' '仅提交照片' '视频保存失败，仅照片已提交' '上传状态查询失败，请重试')"
  if grep -Fq '请勿离开' "$ui" 2>/dev/null; then doc_ui=0; fi
  doc_cases="$(has_all "$cases" '上传离开与恢复（#3491）' 'face_capture_upload_resume_v1' 'has_image' 'has_video' '可离开本页' '上传状态查询失败，请重试')"
  doc_diff="$(has_all "$diff" '#3491' 'A31' '可离开本页' '继续上传视频' 'video_saved' 'AbortController')"
  emit DOC_API_3491 "$doc_api"
  emit DOC_UI_3491 "$doc_ui"
  emit DOC_CASES_3491 "$doc_cases"
  emit DOC_DIFF_3491 "$doc_diff"
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3491 R7：既有核身/证件照 page-smoke 套件 + TestFaceCapture 后端用例回归"
  local vlog="$WORK/vitest-r7.log" glog="$WORK/go-r7.log" vrc=2 grc=2
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        scripts/page-smoke/face-verify-exit-3006.test.jsx \
        scripts/page-smoke/face-verify-status-3314.test.jsx \
        scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx \
        scripts/page-smoke/face-verify-ux-3486.test.jsx \
        scripts/page-smoke/id-photo-flow-3160.test.jsx \
        scripts/page-smoke/id-photo-upload-3007.test.jsx
    ) > "$vlog" 2>&1
    vrc=$?
    strip_ansi "$vlog" > "$vlog.clean"
    grep -E '^(Tests |Test Files |not ok|FAIL )' "$vlog.clean" | tail -40
    if [ "$vrc" -ne 0 ]; then
      echo "VITEST_EXIT=$vrc"
      tail -40 "$vlog.clean" | sed 's/^/# vitest: /'
    fi
  fi
  ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestFaceCapture' -count=1 -v ) > "$glog" 2>&1
  grc=$?
  grep -E '^(ok |FAIL|--- FAIL)' "$glog" | tail -30 || true
  if [ "$grc" -ne 0 ]; then
    echo "GO_TEST_EXIT=$grc"
    tail -40 "$glog" | sed 's/^/# go: /'
  fi
  local vpass=0 gpass=0
  [ "$vrc" -eq 0 ] && vpass=1
  [ "$grc" -eq 0 ] && gpass=1
  emit EXISTING_FACEVERIFY_SUITES_PASS "$vpass"
  emit EXISTING_FACECAPTURE_GO_PASS "$gpass"
  verify_lib_finish "$ISSUE"
}

row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3491 R8：后端 go build ./... + 变更前端文件定向 ESLint（no-undef=0）"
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
      src/components/FaceCaptureUploader.jsx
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
    r1) artifact="$OUT_DIR/R1-status-assets.txt" ;;
    r2) artifact="$OUT_DIR/R2-weapp-leave-cancel.txt" ;;
    r3) artifact="$OUT_DIR/R3-weapp-return-resume.txt" ;;
    r4) artifact="$OUT_DIR/R4-h5-cancel-partial-retry.txt" ;;
    r5) artifact="$OUT_DIR/R5-status-query-failure.txt" ;;
    r6) artifact="$OUT_DIR/R6-docs.txt" ;;
    r7) artifact="$OUT_DIR/R7-regression.txt" ;;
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
