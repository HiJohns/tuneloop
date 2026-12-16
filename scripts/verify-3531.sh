#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3531.sh — evidence runner for #3531
#   证件照上传中/失败「发起人脸识别」CTA 阻断 + 持久提示 + 离页恢复
#
# 用法：bash scripts/verify-3531.sh <r1|r2|r3|r4|r5> [<row> ...]
#   r1 docs/evidence/3531/R1-cta-block-uploading.txt     上传中阻断 CTA（H5 + weapp）+ 视觉禁用 + 持久上传提示
#   r2 docs/evidence/3531/R2-cta-block-failed-retry.txt  失败阻断 CTA + 持久失败反馈 + 重试成功后恢复
#   r3 docs/evidence/3531/R3-restore-after-leave.txt     离页卸载/重挂恢复已保存/失败 + 照片 URL 同步
#   r4 docs/evidence/3531/R4-docs.txt                    核心/用例文档同步（ui.md / id-photos.md）
#   r5 docs/evidence/3531/R5-regression-build-lint.txt   ESLint + build:h5 + build:weapp 原生 HTML 探针 + 既有 page-smoke
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是 docs/evidence/3531/plan.md 的 ## Evidence Contract）。
#   * FIX_REF 可在 fix 提交后 pin 为不可变 commit（默认 HEAD）。
#   * 重命令（vitest / eslint / build）经 heavy-run.sh（host 锁只覆盖单条命令）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3531.sh <r1..r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3531.sh <r1..r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3531
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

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
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
    return 0
  fi
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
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
  run_vitest_row r1 id-photo-face-cta-3531.test.jsx "R1 " \
    "# #3531 R1：证件照上传中阻断「发起人脸识别」CTA（H5 + weapp）+ 持久上传提示 + CTA 弱化" \
    CTA_BLOCKED_UPLOADING_H5 CTA_NO_NAV_UPLOADING_H5 \
    CTA_BLOCKED_UPLOADING_WEAPP CTA_NO_NAV_UPLOADING_WEAPP \
    CTA_DISABLED_VISUAL UPLOADING_HINT_VISIBLE
}

row_r2() {
  run_vitest_row r2 id-photo-face-cta-3531.test.jsx "R2 " \
    "# #3531 R2：证件照上传失败未重试阻断 CTA + 持久失败原因 + 重试成功恢复可跳转" \
    CTA_BLOCKED_FAILED CTA_NO_NAV_FAILED FAILED_HINT_VISIBLE \
    FAILED_HINT_HAS_REASON CTA_RECOVER_AFTER_RETRY
}

row_r3() {
  run_vitest_row r3 id-photo-face-cta-3531.test.jsx "R3 " \
    "# #3531 R3：离页卸载/重挂恢复已保存与失败态 + 返回后照片 URL 同步" \
    RESTORE_SAVED_AFTER_REMOUNT RESTORE_PHOTO_URL_SYNC \
    RESTORE_FAILURE_AFTER_REMOUNT RESTORE_FAILURE_BLOCKS_CTA
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3531 R4：核心文档 ui.md 与用例 id-photos.md 同步 CTA 门禁 / 持久提示 / 离页恢复"
  local ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local doc_ui doc_cases doc_old_absent
  doc_ui="$(has_all "$ui" '#3531' '证件照正在上传，请稍候' '请重新上传后再发起人脸识别' \
    'edit-id-photo-uploading' 'edit-id-photo-upload-failed' 'edit-face-verify-cta' 'opacity: 0.5' '#fef3c7')"
  doc_cases="$(has_all "$cases" '#3531' '上传成功且无失败时始终可用' \
    '证件照上传中/失败入口门禁与离页恢复（#3531）' '证件照正在上传，请稍候' \
    '请重新上传后再发起人脸识别' 'edit-id-photo-uploading' 'edit-id-photo-upload-failed' '#3491')"
  if grep -Fq -- '「发起人脸识别」：**始终可用**' "$cases" 2>/dev/null; then
    doc_old_absent=0
  else
    doc_old_absent=1
  fi
  emit DOC_UI_3531 "$doc_ui"
  emit DOC_CASES_3531 "$doc_cases"
  emit DOC_OLD_ALWAYS_AVAILABLE_ABSENT "$doc_old_absent"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3531 R5：变更前端源文件 ESLint + build:h5/build:weapp 原生 HTML 探针 + 既有 page-smoke 回归"
  local eslint_exit=2 no_undef=999 h5_exit=2 weapp_exit=2 raw_html=999 smoke_pass=0
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    local files_list=(
      src/pages-weapp/profile/edit/EditProfile.jsx
      src/components/IdPhotoUploader.jsx
      src/utils/idPhotoUploadStore.js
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

    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy npm run build:h5
    ) > "$WORK/h5-build.log" 2>&1
    h5_exit=$?
    if [ "$h5_exit" -ne 0 ]; then
      tail -40 "$WORK/h5-build.log" | sed 's/^/# h5-build: /'
    fi

    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy npm run build:weapp
    ) > "$WORK/weapp-build.log" 2>&1
    weapp_exit=$?
    if [ "$weapp_exit" -ne 0 ]; then
      tail -40 "$WORK/weapp-build.log" | sed 's/^/# weapp-build: /'
    fi
    if [ -d "$MOBILE_DIR/dist-weapp" ]; then
      raw_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
    fi

    (
      cd "$MOBILE_DIR" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/vitest run --config vitest.config.js \
        scripts/page-smoke/id-photo-upload-3007.test.jsx \
        scripts/page-smoke/id-photo-flow-3160.test.jsx \
        scripts/page-smoke/face-verify-ux-3486.test.jsx \
        scripts/page-smoke/face-verify-resume-3491.test.jsx
    ) > "$WORK/existing-smoke.log" 2>&1
    local smoke_rc=$?
    strip_ansi "$WORK/existing-smoke.log" > "$WORK/existing-smoke.clean"
    grep -E '^(Tests |Test Files |not ok|FAIL )' "$WORK/existing-smoke.clean" | tail -40
    if [ "$smoke_rc" -ne 0 ]; then
      tail -40 "$WORK/existing-smoke.clean" | sed 's/^/# existing-smoke: /'
    else
      smoke_pass=1
    fi
  fi
  emit ESLINT_UNDEF "$no_undef"
  emit ESLINT_EXIT "$eslint_exit"
  emit H5_BUILD_EXIT "$h5_exit"
  emit WEAPP_BUILD_EXIT "$weapp_exit"
  emit WEAPP_RAW_HTML_COUNT "$raw_html"
  emit EXISTING_PAGE_SMOKE_PASS "$smoke_pass"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-cta-block-uploading.txt" ;;
    r2) artifact="$OUT_DIR/R2-cta-block-failed-retry.txt" ;;
    r3) artifact="$OUT_DIR/R3-restore-after-leave.txt" ;;
    r4) artifact="$OUT_DIR/R4-docs.txt" ;;
    r5) artifact="$OUT_DIR/R5-regression-build-lint.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
