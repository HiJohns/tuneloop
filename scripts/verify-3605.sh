#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3605.sh — evidence runner for #3605
#   weapp pending_review 不完整批次：编辑资料恢复入口 + 核身页无 marker 恢复面板
#
# Usage: bash scripts/verify-3605.sh <r1|r2|r3|r4> [<row> ...]
#   r1  docs/evidence/3605/R1-editprofile-entry.txt
#       vitest run scripts/page-smoke/edit-profile-resume-3605.test.jsx -t EP3605
#   r2  docs/evidence/3605/R2-faceverify-stale-panel.txt
#       vitest run scripts/page-smoke/edit-profile-resume-3605.test.jsx -t FV3605
#   r3  docs/evidence/3605/R3-regression-build.txt
#       ESLint (changed source) + targeted vitest regressions
#       + fresh build:h5 / build:weapp + wxml raw-HTML probe
#   r4  docs/evidence/3605/R4-docs.txt
#       static doc sync checks (ui.md / id-photos.md / h5-weapp-differences.md)
#
# 约定（#3046 / AGENTS.md「证据 runner 与合同 token」）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`；
#     token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账）。
#   * 重命令逐条经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * 产物只写 docs/evidence/3605/R*.txt。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|all) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3605.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3605.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi
if [ "${#ROWS[@]}" -eq 1 ] && [ "${ROWS[0]}" = "all" ]; then
  ROWS=(r1 r2 r3 r4)
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3605
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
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

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }
token_of() {
  local log="$1" name="$2" def="${3:-0}" val
  val="$(grep -hoE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$log" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

pick_node22() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" \
                   "$(ls -d "$HOME"/.nvm/versions/node/v22.*/bin/node 2>/dev/null | tail -1 || true)" \
                   "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

ensure_mobile_deps() {
  [ -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ] && [ ! -e "$REPO/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null || true
  fi
  [ -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]
}

NODE_BIN_PATH="$(pick_node22 || true)"
NODE_DIR=""
if [ -n "$NODE_BIN_PATH" ]; then
  NODE_DIR="$(dirname "$NODE_BIN_PATH")"
fi

run_vitest() { # <label> <log> <test files/args...>
  local label="$1" log="$2"
  shift 2
  if [ -z "$NODE_BIN_PATH" ]; then
    echo "ERROR: Node 22 not found" >&2
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" ./node_modules/.bin/vitest run --config vitest.config.js "$@"
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "${log}.clean"
  grep -E '^(Tests[[:space:]]|Test Files[[:space:]]|FAIL[[:space:]]|not ok|✓ |× )' "${log}.clean" | tail -20 || true
  if [ "$rc" != "0" ]; then
    tail -60 "${log}.clean" | sed "s/^/# $label: /"
  fi
  return "$rc"
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3605 R1：编辑资料 pending_review 不完整批次恢复入口（jsdom render/fireEvent）"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  local log="$WORK/r1.log" rc
  run_vitest "r1" "$log" scripts/page-smoke/edit-profile-resume-3605.test.jsx -t EP3605
  rc=$?
  emit EP3605_ENTRY_VISIBLE "$(token_of "${log}.clean" EP3605_ENTRY_VISIBLE 0)"
  emit EP3605_NO_AUTO_NAV "$(token_of "${log}.clean" EP3605_NO_AUTO_NAV 0)"
  emit EP3605_ENTRY_NAV "$(token_of "${log}.clean" EP3605_ENTRY_NAV 0)"
  emit EP3605_NO_ENTRY_VIDEO_DONE "$(token_of "${log}.clean" EP3605_NO_ENTRY_VIDEO_DONE 0)"
  emit EP3605_NO_ENTRY_QUERY_FAIL "$(token_of "${log}.clean" EP3605_NO_ENTRY_QUERY_FAIL 0)"
  emit EP3605_VITEST_EXIT "$rc"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3605 R2：核身页恢复面板无 marker/失效路径仍可见（jsdom render/fireEvent）"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  local log="$WORK/r2.log" rc
  run_vitest "r2" "$log" scripts/page-smoke/edit-profile-resume-3605.test.jsx -t FV3605
  rc=$?
  emit FV3605_PANEL_NO_MARKER "$(token_of "${log}.clean" FV3605_PANEL_NO_MARKER 0)"
  emit FV3605_STALE_HINT "$(token_of "${log}.clean" FV3605_STALE_HINT 0)"
  emit FV3605_STALE_NO_VIDEO_BTN "$(token_of "${log}.clean" FV3605_STALE_NO_VIDEO_BTN 0)"
  emit FV3605_STALE_RECAPTURE_PHOTO_ONLY "$(token_of "${log}.clean" FV3605_STALE_RECAPTURE_PHOTO_ONLY 0)"
  emit FV3605_MARKER_VIDEO_BTN "$(token_of "${log}.clean" FV3605_MARKER_VIDEO_BTN 0)"
  emit FV3605_VIDEO_DONE_NO_PANEL "$(token_of "${log}.clean" FV3605_VIDEO_DONE_NO_PANEL 0)"
  emit FV3605_VITEST_EXIT "$rc"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3605 R3：变更文件 ESLint + 定向 page-smoke 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  if [ -z "$NODE_BIN_PATH" ]; then
    echo "ERROR: Node 22 not found" >&2
    return 2
  fi

  local eslint_log="$WORK/r3-eslint.log" eslint_rc=2 eslint_undef=999
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" ./node_modules/.bin/eslint \
      src/pages-weapp/profile/edit/EditProfile.jsx src/pages/FaceVerify.jsx
  ) > "$eslint_log" 2>&1
  eslint_rc=$?
  strip_ansi "$eslint_log" > "${eslint_log}.clean"
  eslint_undef="$(grep -c 'no-undef' "${eslint_log}.clean" || true)"
  if [ "$eslint_rc" != "0" ]; then
    tail -30 "${eslint_log}.clean" | sed 's/^/# eslint: /'
  fi
  emit MOBILE_ESLINT_EXIT "$eslint_rc"
  emit MOBILE_ESLINT_UNDEF "$eslint_undef"

  local vitest_log="$WORK/r3-vitest.log" vitest_rc
  run_vitest "r3" "$vitest_log" \
    scripts/page-smoke/edit-profile-resume-3605.test.jsx \
    scripts/page-smoke/face-verify-exit-3006.test.jsx \
    scripts/page-smoke/face-verify-ux-3486.test.jsx \
    scripts/page-smoke/face-verify-resume-3491.test.jsx \
    scripts/page-smoke/face-verify-status-3314.test.jsx \
    scripts/page-smoke/face-verify-exit-click-3573.test.jsx \
    scripts/page-smoke/id-photo-face-cta-3531.test.jsx \
    scripts/page-smoke/id-photo-reset-3517.test.jsx
  vitest_rc=$?
  emit MOBILE_VITEST_EXIT "$vitest_rc"

  local h5_log="$WORK/r3-h5.log" h5_rc=2
  rm -rf "$REPO/frontend-mobile/dist-h5"
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$NODE_DIR:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy npm run build:h5
  ) > "$h5_log" 2>&1
  h5_rc=$?
  strip_ansi "$h5_log" > "${h5_log}.clean"
  echo "H5_BUILD_EXIT=$h5_rc"
  [ "$h5_rc" = "0" ] || tail -30 "${h5_log}.clean" | sed 's/^/# h5: /'
  emit MOBILE_H5_BUILD_EXIT "$h5_rc"

  local weapp_log="$WORK/r3-weapp.log" weapp_rc=2
  rm -rf "$REPO/frontend-mobile/dist-weapp"
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$NODE_DIR:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy npm run build:weapp
  ) > "$weapp_log" 2>&1
  weapp_rc=$?
  strip_ansi "$weapp_log" > "${weapp_log}.clean"
  echo "WEAPP_BUILD_EXIT=$weapp_rc"
  [ "$weapp_rc" = "0" ] || tail -30 "${weapp_log}.clean" | sed 's/^/# weapp: /'
  emit MOBILE_WEAPP_BUILD_EXIT "$weapp_rc"

  local raw_count=999
  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  fi
  emit WEAPP_RAW_HTML_COUNT "$raw_count"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3605 R4：核心文档与 H5↔weapp 平台差异文档同步（静态 grep）"
  local ui_ok=0 cases_ok=0 diff_ok=0
  if grep -Fq '查看实名认证进度' docs/spec/ui/ui.md \
    && grep -Fq '原视频临时文件已失效，请重新采集视频或仅提交照片。' docs/spec/ui/ui.md \
    && grep -Fq '不要求本地 resume marker' docs/spec/ui/ui.md; then
    ui_ok=1
  fi
  if grep -Fq '查看实名认证进度' docs/cases/id-photos.md \
    && grep -Fq '原视频临时文件已失效，请重新采集视频或仅提交照片。' docs/cases/id-photos.md \
    && grep -Fq '不要求本地 marker' docs/cases/id-photos.md; then
    cases_ok=1
  fi
  if grep -Fq '查看实名认证进度' docs/cases/h5-weapp-differences.md \
    && grep -Fq 'marker 缺失/本地路径不可用' docs/cases/h5-weapp-differences.md \
    && grep -Fq '原视频临时文件已失效，请重新采集视频或仅提交照片。' docs/cases/h5-weapp-differences.md; then
    diff_ok=1
  fi
  emit DOC_UI_3605 "$ui_ok"
  emit DOC_CASES_3605 "$cases_ok"
  emit DOC_DIFF_3605 "$diff_ok"
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-editprofile-entry.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-faceverify-stale-panel.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs.txt" ;;
  esac
}

strip_finish_lines() { # <file>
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

rc_all=0
for row in "${ROWS[@]}"; do
  tmp="$WORK/out-$row.txt"
  rc=0
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac > "$tmp" 2>&1
  rc=$?
  strip_finish_lines "$tmp" > "$(artifact_for "$row")"
  if [ "$rc" = "2" ]; then
    rc_all=2
  elif [ "$rc" != "0" ] && [ "$rc_all" = "0" ]; then
    rc_all=1
  fi
done

if all_artifacts_exist; then
  if ! finalize; then
    [ "$rc_all" = "0" ] && rc_all=1
  fi
else
  echo "INFO: not all artifacts generated yet; run 'bash scripts/verify-3605.sh all' to reconcile" >&2
  [ "$rc_all" = "0" ] && rc_all=1
fi

exit "$rc_all"
