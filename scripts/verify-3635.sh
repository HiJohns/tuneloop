#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3635.sh — evidence runner for #3635
#   cadenza deploy.sh：为 tuneloop/tuneloop-pre 创建 uploads_private（#3427 500）
#
# 用法：bash scripts/verify-3635.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3635/R1-script-static.txt
#       `bash -n` + 静态结构断言（函数存在 / 调用早于 systemctl start /
#       uploads_private 只在 tuneloop 分支 / symlink 守卫 / 无递归 chown /
#       显式 -o deploy）
#   r2  docs/evidence/3635/R2-sandbox-tuneloop.txt
#       生产入口 `--runtime-dirs-only` 沙箱行为（tuneloop / tuneloop-pre /
#       beaconiam 负例）
#   r3  docs/evidence/3635/R3-negative-symlink.txt
#       负例（uploads_private symlink / 目标缺失 / 目标是 symlink）
#   r4  docs/evidence/3635/R4-docs-contract.txt
#       ops 文档 5 节 + uploads_private/纠偏/主机副本同步/属主契约/
#       AGREEMENT_SIGNED_DIR 边界 + AGENTS.md 指针
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 与计划 `## Evidence Contract` 自动对账）。
#   * token 的唯一源是计划合同；本脚本只计算/采集取值，不自定义 token 名。
#   * 无重命令（纯 bash 静态检查 + 沙箱脚本），不需要 host 锁。
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3635
DEPLOY="scripts/cadenza/deploy.sh"
TEST="scripts/tests/test_cadenza_deploy_runtime_dirs.sh"
DOC="docs/ops/cadenza-deploy-runtime-dirs.md"
AGENTS="AGENTS.md"
OUT_DIR="docs/evidence/$ISSUE"
SCRATCH="tmp/verify-$ISSUE"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  selfcheck) ;;
  *)
    sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

mkdir -p "$OUT_DIR" "$SCRATCH" || exit 2

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }
emit() { verify_lib_emit "$1"; }

tok() {
  local v
  v="$(sed -n "s/^#3288 $2=\([0-9][0-9]*\)$/\1/p" "$1" 2>/dev/null | tail -1)"
  printf '%s\n' "${v:--}"
}

count_flag() { [ "${1:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0; }

TEST_LOG="$SCRATCH/runtime-dirs.log"
TEST_RC_FILE="$SCRATCH/runtime-dirs.rc"
run_test() {
  if [ ! -s "$TEST_LOG" ]; then
    bash "$TEST" > "$TEST_LOG" 2>&1
    echo "$?" > "$TEST_RC_FILE"
  fi
  cat "$TEST_RC_FILE" 2>/dev/null || echo 1
}

row_r1() {
  [ -f "$DEPLOY" ] || { echo "ERROR: missing $DEPLOY" >&2; return 2; }

  local syntax_rc fn_present call_line start_line private_under guard rec_chown own_literal before_start

  bash -n "$DEPLOY" >/dev/null 2>&1 && syntax_rc=0 || syntax_rc=1

  fn_present="$(count_flag "$(grep -cE '^ensure_runtime_dirs\(\)' "$DEPLOY" 2>/dev/null || true)")"

  call_line="$(grep -nE '^ensure_runtime_dirs "\$TARGET_DIR" "\$SERVICE"' "$DEPLOY" | head -1 | cut -d: -f1)"
  start_line="$(grep -nE '^sudo systemctl start' "$DEPLOY" | head -1 | cut -d: -f1)"
  if [ -n "$call_line" ] && [ -n "$start_line" ] && [ "$call_line" -lt "$start_line" ]; then
    before_start=1
  else
    before_start=0
  fi

  # uploads_private 的 install 必须落在 tuneloop|tuneloop-pre) 分支内
  private_under="$(awk '
    /^ensure_runtime_dirs\(\)/ { infn = 1; next }
    infn && /^}/ { infn = 0 }
    infn && /tuneloop\|tuneloop-pre\)/ { incase = 1; next }
    infn && /beaconiam\|beaconiam-pre\)/ { incase = 0; next }
    infn && /^[[:space:]]*esac/ { incase = 0; next }
    infn && incase && /install[[:space:]].*target\/uploads_private/ { found = 1 }
    END { print (found ? 1 : 0) }
  ' "$DEPLOY")"

  # uploads_private symlink 守卫（fail-closed，install 之前）
  guard="$(awk '
    /^ensure_runtime_dirs\(\)/ { infn = 1; next }
    infn && /^}/ { infn = 0 }
    infn && /\[ -L "\$target\/uploads_private" \]/ { found = 1 }
    END { print (found ? 1 : 0) }
  ' "$DEPLOY")"

  rec_chown="$(grep -cE 'chown[[:space:]]+-R[^#]*(\$TARGET_DIR|\$target|TARGET_DIR)' "$DEPLOY" 2>/dev/null || true)"
  [ -n "$rec_chown" ] || rec_chown=0

  own_literal="$(count_flag "$(grep -cE 'install -d -o deploy -g deploy' "$DEPLOY" 2>/dev/null || true)")"

  printf '%s\n' "$PROV"
  echo "# #3635 R1 — 部署脚本结构与语法（scripts/cadenza/deploy.sh）"
  echo "# call_line=${call_line:-?} start_line=${start_line:-?}（调用必须早于 systemctl start）"
  echo "# uploads_private install 必须位于 tuneloop|tuneloop-pre) 分支内且有 symlink 守卫"
  emit "R1_SYNTAX_RC=$syntax_rc"
  emit "R1_FN_PRESENT=$fn_present"
  emit "R1_CALL_BEFORE_START=$before_start"
  emit "R1_UPLOADS_PRIVATE_UNDER_TUNELOOP=$private_under"
  emit "R1_UPLOADS_PRIVATE_SYMLINK_GUARD=$guard"
  emit "R1_RECURSIVE_TARGET_CHOWN=$rec_chown"
  emit "R1_OWNER_LITERAL_DEPLOY=$own_literal"
}

row_r2() {
  local test_rc
  test_rc="$(run_test)"

  printf '%s\n' "$PROV"
  echo "# #3635 R2 — 沙箱行为：tuneloop / tuneloop-pre / beaconiam 负例（测试整体退出码=$test_rc）"
  echo "# 测试脚本：$TEST"
  emit "R2_TL_RC=$(tok "$TEST_LOG" S2_RC)"
  emit "R2_TL_INSTALL_CALLS=$(tok "$TEST_LOG" S2_INSTALL_CALLS)"
  emit "R2_TL_UPLOADS_PRIVATE_MODE=$(tok "$TEST_LOG" S2_UPLOADS_PRIVATE_MODE)"
  emit "R2_TL_DEBUG_DIRS=$(tok "$TEST_LOG" S2_DEBUG_DIRS)"
  emit "R2_TL_OWNER_ALL=$(tok "$TEST_LOG" S2_OWNER_ALL)"
  emit "R2_TL_PRE_RC=$(tok "$TEST_LOG" S8_RC)"
  emit "R2_TL_PRE_UPLOADS_PRIVATE_MODE=$(tok "$TEST_LOG" S8_UPLOADS_PRIVATE_MODE)"
  emit "R2_TL_PRE_DEBUG_DIRS=$(tok "$TEST_LOG" S8_DEBUG_DIRS)"
  emit "R2_BEACONIAM_UPLOADS_PRIVATE_DIRS=$(tok "$TEST_LOG" S1_UPLOADS_PRIVATE_DIRS)"
}

row_r3() {
  local test_rc
  test_rc="$(run_test)"

  printf '%s\n' "$PROV"
  echo "# #3635 R3 — 负例：uploads_private symlink / 目标缺失 / 目标是 symlink（测试整体退出码=$test_rc）"
  emit "R3_BAD_SYMLINK_RC=$(tok "$TEST_LOG" S9_RC)"
  emit "R3_BAD_SYMLINK_CALLS=$(tok "$TEST_LOG" S9_INSTALL_CALLS)"
  emit "R3_BAD_SYMLINK_LINK_INTACT=$(tok "$TEST_LOG" S9_SYMLINK_INTACT)"
  emit "R3_BAD_SYMLINK_TARGET_UNCHANGED=$(tok "$TEST_LOG" S9_TARGET_UNCHANGED)"
  emit "R3_MISSING_TARGET_RC=$(tok "$TEST_LOG" S3_RC)"
  emit "R3_TARGET_IS_SYMLINK_RC=$(tok "$TEST_LOG" S4_RC)"
}

row_r4() {
  local sections doc_private repair_tuneloop host_sync owner agreement agents_ptr
  [ -f "$DOC" ] || { echo "ERROR: missing $DOC" >&2; return 2; }

  sections="$(grep -c '^## ' "$DOC" 2>/dev/null || true)"
  [ -n "$sections" ] || sections=0
  doc_private="$(count_flag "$(grep -c 'uploads_private' "$DOC" 2>/dev/null || true)")"
  repair_tuneloop="$(count_flag "$(grep -c -- '--runtime-dirs-only /opt/tuneloop-pre/apps/tuneloop-pre tuneloop-pre' "$DOC" 2>/dev/null || true)")"
  host_sync="$(count_flag "$(grep -c '/opt/flow/deploy.sh' "$DOC" 2>/dev/null || true)")"
  owner="$(count_flag "$(grep -c 'deploy:deploy' "$DOC" 2>/dev/null || true)")"
  agreement="$(count_flag "$(grep -c 'AGREEMENT_SIGNED_DIR' "$DOC" 2>/dev/null || true)")"
  if grep -q 'uploads_private' "$AGENTS" 2>/dev/null && grep -q 'cadenza-deploy-runtime-dirs\.md' "$AGENTS" 2>/dev/null; then
    agents_ptr=1
  else
    agents_ptr=0
  fi

  printf '%s\n' "$PROV"
  echo "# #3635 R4 — 文档契约（$DOC，二级标题必须恰好 5 节）+ AGENTS.md 指针"
  echo "# 必须包含 uploads_private、tuneloop-pre 纠偏、主机副本 /opt/flow/deploy.sh、"
  echo "# deploy:deploy、AGREEMENT_SIGNED_DIR 静态根边界"
  emit "R4_DOC_SECTIONS=$sections"
  emit "R4_DOC_UPLOADS_PRIVATE=$doc_private"
  emit "R4_DOC_REPAIR_TUNELOOP=$repair_tuneloop"
  emit "R4_DOC_HOST_SYNC=$host_sync"
  emit "R4_DOC_OWNER_CONTRACT=$owner"
  emit "R4_DOC_AGREEMENT_DIR_GUARD=$agreement"
  emit "R4_AGENTS_POINTER=$agents_ptr"
}

row_out() {
  case "$1" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    *) return 2 ;;
  esac
}

art_of() {
  case "$1" in
    r1) echo "$OUT_DIR/R1-script-static.txt" ;;
    r2) echo "$OUT_DIR/R2-sandbox-tuneloop.txt" ;;
    r3) echo "$OUT_DIR/R3-negative-symlink.txt" ;;
    r4) echo "$OUT_DIR/R4-docs-contract.txt" ;;
  esac
}

ensure_siblings() {
  [ "${VERIFY_3635_NO_SIBLING:-0}" = "1" ] && return 0
  local m art
  for m in r1 r2 r3 r4; do
    [ "$m" = "$MODE" ] && continue
    art="$(art_of "$m")"
    [ -s "$art" ] && continue
    ( VERIFY_3635_NO_SIBLING=1 row_out "$m" > "$art" 2>&1 ) || true
  done
  return 0
}

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4)"
  verify_lib_finish "$ISSUE"
  exit $?
fi

ensure_siblings
row_out "$MODE"
verify_lib_finish "$ISSUE"
exit $?
