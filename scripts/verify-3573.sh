#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3573.sh — evidence runner for #3573
#   FaceVerify <Text onClick> 在 weapp 重渲染时触发 Taro 4.2.0 removeEventListener 崩溃
#
# 用法：bash scripts/verify-3573.sh <r1|r2|r3> [<row> ...]
#   r1 docs/evidence/3573/R1-runtime-compat.txt
#   r2 docs/evidence/3573/R2-faceverify-exit-controls.txt
#   r3 docs/evidence/3573/R3-mobile-build-regression.txt
#
# 约定（#3046 / AGENTS.md「证据 runner 与合同 token」）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`；
#     token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账）。
#   * 重命令（vitest / eslint / build）逐条经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * 产物只写 docs/evidence/3573/R*.txt。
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
    *)
      echo "usage: bash scripts/verify-3573.sh <r1|r2|r3> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3573.sh <r1|r2|r3> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3573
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

run_vitest() { # <label> <log> <test files...>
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
  echo "# #3573 R1：weapp 运行时兼容层（pure-text/pure-image 别名 + removeEventListener 第三参归一）"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  local log="$WORK/r1.log" rc
  run_vitest "r1" "$log" scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx
  rc=$?
  emit WRT_RAW_OPTIONS_THROWS "$(token_of "$log" WRT_RAW_OPTIONS_THROWS 0)"
  emit WRT_RAW_MISSING_ALIAS_THROWS "$(token_of "$log" WRT_RAW_MISSING_ALIAS_THROWS 0)"
  emit WRT_PATCHED_OPTIONS_SAFE "$(token_of "$log" WRT_PATCHED_OPTIONS_SAFE 0)"
  emit WRT_PATCHED_MISSING_ALIAS_SAFE "$(token_of "$log" WRT_PATCHED_MISSING_ALIAS_SAFE 0)"
  emit WRT_ALIAS_FALLBACK_OK "$(token_of "$log" WRT_ALIAS_FALLBACK_OK 0)"
  emit WRT_HANDLER_REMOVED "$(token_of "$log" WRT_HANDLER_REMOVED 0)"
  emit WRT_VITEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3573 R2：FaceVerify 出口 View 承载点击 + 自动核身表单输入状态更新（真实 render/fireEvent）"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  local log="$WORK/r2.log" rc
  run_vitest "r2" "$log" scripts/page-smoke/face-verify-exit-click-3573.test.jsx
  rc=$?
  emit FY3573_AUTO_EXIT_WRAPPED "$(token_of "$log" FY3573_AUTO_EXIT_WRAPPED 0)"
  emit FY3573_MANUAL_EXIT_WRAPPED "$(token_of "$log" FY3573_MANUAL_EXIT_WRAPPED 0)"
  emit FY3573_TEXT_DIRECT_CLICK "$(token_of "$log" FY3573_TEXT_DIRECT_CLICK 1)"
  emit FY3573_AUTO_INPUT_NAME "$(token_of "$log" FY3573_AUTO_INPUT_NAME 0)"
  emit FY3573_AUTO_INPUT_ID "$(token_of "$log" FY3573_AUTO_INPUT_ID 0)"
  emit FY3573_AUTO_SUBMIT_ENABLED "$(token_of "$log" FY3573_AUTO_SUBMIT_ENABLED 0)"
  emit FY3573_AUTO_PROFILE_NAV "$(token_of "$log" FY3573_AUTO_PROFILE_NAV 0)"
  emit FY3573_VITEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3573 R3：入口接线 + FaceVerify 静态断言 + ESLint + 定向 vitest + fresh H5/weapp 构建 + wxml 探针"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  if [ -z "$NODE_BIN_PATH" ]; then
    echo "ERROR: Node 22 not found" >&2
    return 2
  fi

  local app_wired=0
  if grep -q "from './platform/taroRuntimeCompat'" "$REPO/frontend-mobile/src/app.tsx" && \
     grep -qE '^[[:space:]]*installTaroRuntimeCompat\(\)' "$REPO/frontend-mobile/src/app.tsx"; then
    app_wired=1
  fi
  emit APP_ENTRY_COMPAT_WIRED "$app_wired"

  local text_onclick_count
  text_onclick_count="$("$NODE_BIN_PATH" -e "
    const fs = require('fs');
    const s = fs.readFileSync('frontend-mobile/src/pages/FaceVerify.jsx', 'utf8');
    const m = s.match(/<Text\\b[^>]*\\bonClick\\s*=/gs);
    process.stdout.write(String(m ? m.length : 0));
  " 2>/dev/null || echo 999)"
  emit FACEVERIFY_TEXT_ONCLICK_COUNT "$text_onclick_count"

  local eslint_log="$WORK/r3-eslint.log" eslint_rc=2 eslint_undef=999
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" ./node_modules/.bin/eslint \
      src/platform/taroRuntimeCompat.js src/app.tsx src/pages/FaceVerify.jsx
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
    scripts/page-smoke/weapp-runtime-remove-listener-3573.test.jsx \
    scripts/page-smoke/face-verify-exit-click-3573.test.jsx \
    scripts/page-smoke/face-verify-exit-3006.test.jsx \
    scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx \
    scripts/page-smoke/face-verify-resume-3491.test.jsx \
    scripts/page-smoke/face-verify-status-3314.test.jsx \
    scripts/page-smoke/face-verify-ux-3486.test.jsx \
    scripts/page-smoke/id-photo-flow-3160.test.jsx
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

  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-runtime-compat.txt" ;;
    r2) artifact="$OUT_DIR/R2-faceverify-exit-controls.txt" ;;
    r3) artifact="$OUT_DIR/R3-mobile-build-regression.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
    esac
  } > "$artifact" 2>&1
  rc=$?
  cat "$artifact"
  if [ "$rc" = "2" ]; then
    rc_all=2
  elif [ "$rc" != "0" ] && [ "$rc_all" = "0" ]; then
    rc_all=1
  fi
done

exit "$rc_all"
