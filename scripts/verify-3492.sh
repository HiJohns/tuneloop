#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3492.sh — evidence runner for #3492
#   [Follow-up][UX] 网点管理员人员管理入口重复；申请创建后缺少审批去向提示
#
# 用法：bash scripts/verify-3492.sh <r1|r2|r3|r4|r5> [r1 ...]
#   r1  docs/evidence/3492/R1-util-redgreen.txt
#       node --test siteMemberEntry.test.mjs（入口派生/指南常量）+ 旧源码红绿对照
#   r2  docs/evidence/3492/R2-static-wiring.txt
#       node --test siteMemberIA-3492 / siteMemberApplyWiring-2939 / deferredRolesWiring-2801
#   r3  docs/evidence/3492/R3-modal-render.txt
#       scripts/verify-3492-ui.mjs modal（真实 DOM：直接添加立即生效 / 40311→申请审批提示）
#   r4  docs/evidence/3492/R4-entries-render.txt
#       scripts/verify-3492-ui.mjs entries（site_admin/merchant_admin/InviteManagement 渲染）
#   r5  docs/evidence/3492/R5-build-docs.txt
#       eslint（5 个改动源文件）+ frontend-pc build + ui.md 同步断言
#
# 约定：
#   * 首行 provenance（verify_lib_provenance）、末行 RESULT（verify_lib_finish 对账）。
#   * 每个模式只写自己的 artifact（先落 tmp/ 再 cp，避免 tracked 截断造成 dirty）。
#   * 重命令经 heavy-run.sh 持 host 锁（单条命令粒度，不包住整批）。
#   * verify_lib_finish 每次对账全部 5 行：首遍必有部分行 FAIL（预期）；
#     以第二遍（产物齐备、树干净）为验收值。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="61bcccacd639cdd5f76a73388d8a779b340ec5b8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="b57c12b401cefef0e76c05582bc1a77d251ab496"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-5]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3492
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# fix commit：按 commit message 定位，缺失时回退 HEAD（不硬编码 issue 标识）。
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  [ -n "$FIX_REF" ] || FIX_REF="HEAD"
fi
export FIX_REF

# 旧源码负例基线：锚到**首个** fix(issue-3492) 提交的父提交，而不是最新 fix 的父提交
#（最新 fix 的父提交可能已是修复后源码）。测试可显式读取 OLD_SOURCE_REF。
if [ -z "${OLD_SOURCE_REF:-}" ]; then
  first_fix="${first_fix:-$FIX_FIRST_PIN}"
  [ -n "$first_fix" ] || first_fix="$FIX_REF"
  OLD_SOURCE_REF="${first_fix}^"
fi
export OLD_SOURCE_REF

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# emit_named <log> NAME... — normalise `# NAME=VALUE` from node --test and emit
# only the contract-relevant token lines (a missing token is emitted as MISSING).
emit_named() {
  local log="$1"; shift
  local name value
  while [ $# -gt 0 ]; do
    name="$1"; shift
    value="$(sed -n "s/^${name}=//p" "$log" | tail -1)"
    printf '%s=%s\n' "$name" "${value:-MISSING}"
  done
}

write_artifact() { # write_artifact <mode> <body-file> <cmd-failed>
  local mode="$1" body="$2" cmd_failed="${3:-0}" target finish rc=0
  case "$mode" in
    r1) target="$OUT_DIR/R1-util-redgreen.txt" ;;
    r2) target="$OUT_DIR/R2-static-wiring.txt" ;;
    r3) target="$OUT_DIR/R3-modal-render.txt" ;;
    r4) target="$OUT_DIR/R4-entries-render.txt" ;;
    r5) target="$OUT_DIR/R5-build-docs.txt" ;;
  esac
  finish="$WORK/finish-$mode.txt"
  {
    verify_lib_provenance "$ISSUE"
    cat "$body"
  } > "$WORK/final-$mode.txt"
  cp "$WORK/final-$mode.txt" "$target"
  # 对本合同全部 5 行对账（先落本产物再对账，避免读到旧产物）；
  # 被测命令失败时也强制判 FAIL（不得只靠 token 文本判绿）。
  verify_lib_finish "$ISSUE" > "$finish" 2>&1 || rc=1
  {
    grep -v '^RESULT: ' "$finish" || true
    if [ "$rc" = "0" ] && [ "$cmd_failed" = "0" ]; then
      verify_lib_result pass
    else
      verify_lib_result fail
      rc=1
    fi
  } >> "$target"
  if [ "$rc" != "0" ]; then RC=1; fi
  return "$rc"
}

run_r1() {
  local log="$WORK/r1-node.log" node_rc=0 old_src="" old_two=0 has_manage=0 has_apply=0 has_can=0
  ( cd "$REPO/frontend-pc" && heavy node --test tests/siteMemberEntry.test.mjs ) > "$log" 2>&1 || node_rc=$?
  sed -i 's/^# //' "$log" 2>/dev/null || true
  printf '# node_test_exit=%s\n' "$node_rc"
  if [ "$node_rc" != "0" ]; then
    MODE_FAILED=1
    return 0
  fi
  emit_named "$log" \
    ENTRY_SITE_ADMIN_CREATE ENTRY_SITE_ADMIN_MANAGE ENTRY_SITE_ADMIN_ADD \
    ENTRY_SITE_ADMIN_INVITES ENTRY_SITE_ADMIN_LEGACY_APPLY \
    ENTRY_MERCHANT_CREATE ENTRY_MERCHANT_INVITES ENTRY_MERCHANT_ADD \
    ENTRY_SYSTEM_CREATE ENTRY_SYSTEM_INVITES ENTRY_SITE_MEMBER_NONE \
    ENTRY_UNKNOWN_CREATE ENTRY_UNKNOWN_INVITES \
    GUIDE_APPROVER_ROLE GUIDE_ENTRY_LABEL GUIDE_DIRECT_IMMEDIATE GUIDE_APPLY_APPROVAL
  local first_fix
  first_fix="${first_fix:-$FIX_FIRST_PIN}"
  [ -n "$first_fix" ] || first_fix="$FIX_REF"
  old_src="$(git show "${first_fix}^:frontend-pc/src/pages/StaffManagement.jsx" 2>/dev/null || true)"
  case "$old_src" in
    *网点成员管理*) has_manage=1 ;;
    *) has_manage=0 ;;
  esac
  case "$old_src" in
    *申请加入*) has_apply=1 ;;
    *) has_apply=0 ;;
  esac
  case "$old_src" in
    *siteEntries.canApplyJoin*) has_can=1 ;;
    *) has_can=0 ;;
  esac
  if [ "$has_manage" = "1" ] && [ "$has_apply" = "1" ] && [ "$has_can" = "1" ]; then
    old_two=1
  fi
  printf 'REDGREEN_OLD_TWO_ENTRIES=%s\n' "$old_two"
}

run_r2() {
  local log="$WORK/r2-node.log" node_rc=0
  ( cd "$REPO/frontend-pc" && heavy node --test \
      tests/siteMemberIA-3492.test.mjs \
      tests/siteMemberApplyWiring-2939.test.mjs \
      tests/deferredRolesWiring-2801.test.mjs ) > "$log" 2>&1 || node_rc=$?
  sed -i 's/^# //' "$log" 2>/dev/null || true
  printf '# node_test_exit=%s\n' "$node_rc"
  if [ "$node_rc" != "0" ]; then
    MODE_FAILED=1
    return 0
  fi
  emit_named "$log" \
    STATIC_STAFF_OLD_APPLY_ENTRY STATIC_STAFF_SINGLE_ADD_BUTTON \
    STATIC_STAFF_MANAGE_BUTTON STATIC_STAFF_EMBED_HIDE_ADD \
    STATIC_STAFF_ADD_MODAL_COUNT STATIC_STAFF_MERCHANT_INVITE_ENTRY \
    STATIC_STAFF_SITE_ADMIN_INVITE_ENTRY STATIC_INVITE_DEFAULT_PENDING \
    STATIC_INVITE_TITLE STATIC_MODAL_GUIDE_IMPORT \
    STATIC_MODAL_SINGLE_TITLE STATIC_MODAL_OLD_APPLY_TITLE \
    WIRING_CATCH_GUARD WIRING_RESPONSE_BRANCH_KEPT \
    SITE_EXISTING_CONSUMES MERCHANT_EXISTING_CONSUMES
}

run_r3() {
  local log="$WORK/r3-ui.log" ui_rc=0
  heavy node "$REPO/scripts/verify-3492-ui.mjs" modal > "$log" 2>&1 || ui_rc=$?
  printf '# ui_harness_exit=%s\n' "$ui_rc"
  if [ "$ui_rc" != "0" ]; then
    MODE_FAILED=1
    if [ "$ui_rc" = "2" ]; then printf 'CHROMIUM_NOT_FOUND=1\n'; fi
    return 0
  fi
  emit_named "$log" \
    UI_MODAL_TITLE_ADD UI_MODAL_TITLE_APPLY UI_SEMANTICS_DIRECT_IMMEDIATE \
    UI_SEMANTICS_APPLY_APPROVAL UI_SEMANTICS_APPROVER_ROLE UI_SEMANTICS_ENTRY_LABEL \
    UI_MODAL_FIELD_LABELS UI_DIRECT_ADD_POST_COUNT UI_DIRECT_ADD_SUCCESS_TITLE \
    UI_DIRECT_ADD_IMMEDIATE_TEXT UI_NEED_APPLY_PROMPT UI_APPLY_POST_COUNT \
    UI_APPLY_SUCCESS_TITLE UI_APPLY_SUCCESS_APPROVER UI_APPLY_SUCCESS_ENTRY \
    UI_40311_NO_DIRECT_SUCCESS UI_INITIAL_PASSWORD_TITLE \
    UI_INITIAL_PASSWORD_VALUE UI_INITIAL_PASSWORD_NO_ERRORS
}

run_r4() {
  local log="$WORK/r4-ui.log" ui_rc=0
  heavy node "$REPO/scripts/verify-3492-ui.mjs" entries > "$log" 2>&1 || ui_rc=$?
  printf '# ui_harness_exit=%s\n' "$ui_rc"
  if [ "$ui_rc" != "0" ]; then
    MODE_FAILED=1
    if [ "$ui_rc" = "2" ]; then printf 'CHROMIUM_NOT_FOUND=1\n'; fi
    return 0
  fi
  emit_named "$log" \
    UI_SITE_ADMIN_ADD_BUTTONS UI_SITE_ADMIN_OLD_APPLY_BUTTONS \
    UI_SITE_ADMIN_CREATE_BUTTONS UI_SITE_ADMIN_MANAGE_BUTTONS \
    UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD UI_SITE_ADMIN_ADD_MODAL_OPEN \
    UI_MERCHANT_INVITE_ENTRY UI_MERCHANT_DIRECT_ENTRY UI_MERCHANT_SITE_ADD_BUTTONS \
    UI_INVITE_PAGE_TITLE UI_INVITE_DEFAULT_PENDING UI_INVITE_PENDING_ROWS
}

run_r5() {
  local es_log="$WORK/r5-eslint.log" build_log="$WORK/r5-build.log"
  local eslint_rc=0 build_rc=0 eslint_ok=0 build_ok=0
  ( cd "$REPO/frontend-pc" && heavy ./node_modules/.bin/eslint \
      src/utils/siteMemberEntry.js \
      src/components/SiteMemberApplyModal.jsx \
      src/components/SiteMemberManagement.jsx \
      src/pages/StaffManagement.jsx \
      src/pages/InviteManagement.jsx ) > "$es_log" 2>&1 || eslint_rc=$?
  [ "$eslint_rc" = "0" ] && eslint_ok=1
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$build_log" 2>&1 || build_rc=$?
  [ "$build_rc" = "0" ] && build_ok=1

  local doc="$REPO/docs/spec/ui/ui.md"
  local single=0 guide=0 comp=0 pending=0
  if grep -Fq '唯一「添加成员」' "$doc"; then single=1; fi
  if grep -Fq 'APPROVAL_GUIDE' "$doc" && grep -Fq '商户管理员' "$doc" && grep -Fq '人员管理 → 申请/邀请管理' "$doc"; then guide=1; fi
  if grep -Fq 'SiteMemberApplyModal.jsx' "$doc"; then comp=1; fi
  if grep -Fq '默认筛选 `pending_approval`' "$doc"; then pending=1; fi

  if [ "$eslint_rc" != "0" ] || [ "$build_rc" != "0" ]; then
    MODE_FAILED=1
  fi
  printf '# eslint_exit=%s build_exit=%s\n' "$eslint_rc" "$build_rc"
  printf 'ESLINT_OK=%s\n' "$eslint_ok"
  printf 'BUILD_OK=%s\n' "$build_ok"
  printf 'DOC_UI_SINGLE_ADD=%s\n' "$single"
  printf 'DOC_UI_APPROVAL_GUIDE=%s\n' "$guide"
  printf 'DOC_UI_COMPONENT_NAME=%s\n' "$comp"
  printf 'DOC_UI_DEFAULT_PENDING=%s\n' "$pending"
}

RC=0
for mode in "${MODES[@]}"; do
  body="$WORK/body-$mode.txt"
  MODE_FAILED=0
  "run_$mode" > "$body"
  write_artifact "$mode" "$body" "$MODE_FAILED" || RC=1
done

verify_lib_finish "$ISSUE" || RC=1
exit "$RC"
