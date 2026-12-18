#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3603.sh — evidence runner for #3603
#   PC 实名审核队列合并「认证对象」与「第二证件类型」为单一最左纯文本列
#
# 用法：bash scripts/verify-3603.sh <r1|r2|r3> [row ...]
#   r1  docs/evidence/3603/R1-pc-merged-target.txt
#       esbuild 打包真实 FaceReviewPage + MemoryRouter + fetch stub +
#       headless Chromium 真实 DOM render（队列 7 行 + 2 条历史 + 弹窗）
#   r2  docs/evidence/3603/R2-docs.txt
#       docs/spec/ui/ui.md + docs/cases/id-photos.md 静态口径断言
#   r3  docs/evidence/3603/R3-regression-build.txt
#       Node 22 单测 + ESLint no-undef/exit + PC vite build + 旧 DOM harness 回归
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 按计划合同对账；token 唯一源 = plan.md Evidence Contract）。
#   * 重命令（Chromium/esbuild / node --test / eslint / vite build）经 heavy-run.sh
#     --scope host 单条持锁。
#   * Chromium 缺失 → exit 2（基础设施错误），不得当 PASS。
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
      echo "usage: bash scripts/verify-3603.sh <r1|r2|r3> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3603.sh <r1|r2|r3> [row ...]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3603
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

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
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

ensure_pc_deps() {
  [ -e "$REPO/frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-pc/node_modules" ] && [ ! -e "$REPO/frontend-pc/node_modules" ]; then
    ln -s "$main/frontend-pc/node_modules" "$REPO/frontend-pc/node_modules" 2>/dev/null || true
  fi
  [ -e "$REPO/frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js" ]
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3603 R1：PC 审核队列合并「认证对象」列真实 DOM 证据（7 行队列 + 弹窗/历史）"
  local node_bin log="$WORK/r1.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_pc_deps; then
    echo "ERROR: frontend-pc deps missing" >&2
    return 2
  fi
  ( cd "$REPO" && VERIFY_OUT="$WORK/r1.json" heavy "$node_bin" scripts/verify-3603.mjs ) > "$log" 2>&1
  rc=$?
  printf 'HARNESS_EXIT=%s\n' "$rc"
  grep -E '^(HARNESS_OK|HARNESS_ASSERT_OK|R1_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" | head -40 || true
  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    return 2
  fi
  if [ "$rc" != "0" ]; then
    tail -30 "$log" | sed 's/^/# node: /'
  fi
  for token in R1_COLUMNS_OK R1_ID_TARGET_OK R1_TYPE_TARGETS_OK R1_UNSET_TARGET_OK \
               R1_NO_TYPE_PREFIX_OK R1_MODAL_TYPE_OK R1_HISTORY_TYPE_OK R1_RENDER_ERRORS; do
    emit "$token" "$(token_of "$log" "$token" 0)"
  done
  emit R1_NODE_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3603 R2：核心/用例文档合并列口径静态核对"
  local ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local ui_merged cases_merged old_absent modal_kept=1 f
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  ui_merged="$(has_all "$ui" '认证对象（#3560）' '#3603 合并列口径' 'queue-review-target' \
    '第二证件（未指定类型）' '学生证' '教职工证' '工作证' '其他' '「身份证」' \
    '无独立「第二证件类型」列')"
  cases_merged="$(has_all "$cases" '认证对象合并列（#3560/#3603）' 'queue-review-target' \
    '第二证件（未指定类型）' '学生证' '教职工证' '工作证' '其他')"
  old_absent=1
  for f in "$ui" "$cases"; do
    if grep -Fq -e '新增「第二证件类型」列' -e '第二证件类型列显示 `-`' \
         -e '第二证件类型列（#3562）' -e '队列「第二证件类型」列' \
         -e '队列在「认证对象」列后新增' -e '其他 `kind` 显示 `-`' "$f" 2>/dev/null; then
      old_absent=0
    fi
  done
  if [ "$(has_all "$ui" 'second-doc-history-type' 'second-doc-type-unset' \
        'history-second-doc-type' '未指定（历史数据）')" != "1" ]; then
    modal_kept=0
  fi
  if [ "$(has_all "$cases" 'second-doc-history-type' 'second-doc-type-unset' \
        '未指定（历史数据）')" != "1" ]; then
    modal_kept=0
  fi
  emit R2_UI_MERGED "$ui_merged"
  emit R2_CASES_MERGED "$cases_merged"
  emit R2_OLD_COLUMN_ABSENT "$old_absent"
  emit R2_MODAL_DOC_KEPT "$modal_kept"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3603 R3：Node 单测 + ESLint + PC build + 旧 DOM harness 回归"
  local node_bin rc undef
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_pc_deps; then
    echo "ERROR: frontend-pc deps missing" >&2
    return 2
  fi

  # 1) Node 22 单测（新增 #3603 真值表 + 既有 faceReviewKind / faceReviewCheck-3298）
  ( cd "$REPO" && heavy "$node_bin" --test \
      frontend-pc/tests/faceReviewTarget-3603.test.mjs \
      frontend-pc/tests/faceReviewKind.test.mjs \
      frontend-pc/tests/faceReviewCheck-3298.test.mjs ) > "$WORK/unit.log" 2>&1
  local unit_rc=$?
  printf 'NODE_UNIT_EXIT=%s\n' "$unit_rc"
  grep -E '^(# (tests|pass|fail)|not ok|R[0-9]_[A-Z0-9_]+=)' "$WORK/unit.log" | tail -30 || true
  if [ "$unit_rc" != "0" ]; then
    tail -40 "$WORK/unit.log" | sed 's/^/# unit: /'
  fi

  # 2) ESLint（变更文件 no-undef=0 且 exit 0）
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js \
      src/pages/admin/face-review/index.jsx \
      src/utils/faceReviewCheck.js --format json ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
  local eslint_rc=$?
  undef=999
  if [ -s "$WORK/eslint.json" ]; then
    undef="$("$node_bin" -e 'const fs=require("fs"); try { const r=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/eslint.json")"
  else
    cat "$WORK/eslint.err" | sed 's/^/# eslint: /'
  fi
  [ -n "$undef" ] || undef=999
  printf 'ESLINT_UNDEF=%s ESLINT_EXIT=%s\n' "$undef" "$eslint_rc"
  if [ "$eslint_rc" != "0" ] || [ "$undef" != "0" ]; then
    tail -20 "$WORK/eslint.err" | sed 's/^/# eslint: /'
  fi

  # 3) PC vite build
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$WORK/pc-build.log" 2>&1
  local build_rc=$?
  printf 'PC_BUILD_EXIT=%s\n' "$build_rc"
  if [ "$build_rc" != "0" ]; then
    tail -30 "$WORK/pc-build.log" | sed 's/^/# pc-build: /'
  fi

  # 4) 更新后的旧 DOM harness 回归（#3562 / #3548 / #3560）
  ( cd "$REPO" && VERIFY_OUT="$WORK/legacy-3562.json" heavy "$node_bin" scripts/verify-3562.mjs ) > "$WORK/legacy-3562.log" 2>&1
  local rc3562=$?
  ( cd "$REPO" && VERIFY_OUT="$WORK/legacy-3548.json" heavy "$node_bin" scripts/verify-3548.mjs page ) > "$WORK/legacy-3548.log" 2>&1
  local rc3548=$?
  ( cd "$REPO" && VERIFY_OUT="$WORK/legacy-3560.json" heavy "$node_bin" scripts/verify-3560.mjs page ) > "$WORK/legacy-3560.log" 2>&1
  local rc3560=$?
  printf 'LEGACY_3562_EXIT=%s LEGACY_3548_EXIT=%s LEGACY_3560_EXIT=%s\n' "$rc3562" "$rc3548" "$rc3560"
  grep -E '^HARNESS_ASSERT_OK=' "$WORK/legacy-3562.log" "$WORK/legacy-3548.log" "$WORK/legacy-3560.log" 2>/dev/null || true
  if { [ "$rc3562" = "2" ] && grep -q 'CHROMIUM_NOT_FOUND' "$WORK/legacy-3562.log"; } || \
     { [ "$rc3548" = "2" ] && grep -q 'CHROMIUM_NOT_FOUND' "$WORK/legacy-3548.log"; } || \
     { [ "$rc3560" = "2" ] && grep -q 'CHROMIUM_NOT_FOUND' "$WORK/legacy-3560.log"; }; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    return 2
  fi
  if [ "$rc3562" != "0" ]; then tail -25 "$WORK/legacy-3562.log" | sed 's/^/# legacy-3562: /'; fi
  if [ "$rc3548" != "0" ]; then tail -25 "$WORK/legacy-3548.log" | sed 's/^/# legacy-3548: /'; fi
  if [ "$rc3560" != "0" ]; then tail -25 "$WORK/legacy-3560.log" | sed 's/^/# legacy-3560: /'; fi

  emit R3_NODE_UNIT_EXIT "$unit_rc"
  emit R3_ESLINT_UNDEF "$undef"
  emit R3_ESLINT_EXIT "$eslint_rc"
  emit R3_PC_BUILD_EXIT "$build_rc"
  emit R3_LEGACY_3562_EXIT "$rc3562"
  emit R3_LEGACY_3548_EXIT "$rc3548"
  emit R3_LEGACY_3560_EXIT "$rc3560"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-pc-merged-target.txt" ;;
    r2) artifact="$OUT_DIR/R2-docs.txt" ;;
    r3) artifact="$OUT_DIR/R3-regression-build.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  if [ "$rc" = "2" ]; then
    rc_all=2
  elif [ "$rc" != "0" ] && [ "$rc_all" = "0" ]; then
    rc_all=1
  fi
done

exit "$rc_all"
