#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3288.sh — evidence runner for #3288
#   cadenza deploy.sh：beaconiam 应用目录 / debug 属主统一 deploy:deploy
#
# 用法：bash scripts/verify-3288.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3288/R1-script-static.txt
#       `bash -n` + 静态结构断言（函数存在 / 调用早于 systemctl start /
#       debug 只在 beaconiam 分支 / 无递归 chown 到 TARGET_DIR / 显式 -o deploy）
#   r2  docs/evidence/3288/R2-sandbox-beaconiam.txt
#       生产入口 `--runtime-dirs-only` 沙箱行为（三目录 755、属主来源、
#       symlink 与 release 快照零改动）
#   r3  docs/evidence/3288/R3-negative-idempotent.txt
#       负例与幂等（tuneloop 不建 debug、缺失/symlink/缺参 exit 1、二次运行、
#       含空格路径）
#   r4  docs/evidence/3288/R4-docs-and-sync.txt
#       ops 文档 5 节 + 纠偏命令 + 主机副本同步 + 属主契约 + AGENTS.md 指针
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 与计划 `## Evidence Contract` 自动对账）。
#   * token 的唯一源是计划合同；本脚本只计算/采集取值，不自定义 token 名。
#   * 无重命令（纯 bash 静态检查 + 沙箱脚本），不需要 host 锁。
#   * 逐行重跑顺序 r1 → r2 → r3 → r4；每个 mode 只把自己的产物写到 stdout。
#     为了让单行也能独立对账，缺失的兄弟产物会在本次运行内按同一实现补齐
#     （`VERIFY_3288_NO_SIBLING=1` 可关闭）。
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3288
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
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

mkdir -p "$OUT_DIR" "$SCRATCH" || exit 2

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

emit() { verify_lib_emit "$1"; }

# tok <log> <NAME> — 采集 `#3288 NAME=<int>` 的取值；缺失（含 FAIL 标记）输出 "-"。
tok() {
  local v
  v="$(sed -n "s/^#3288 $2=\([0-9][0-9]*\)$/\1/p" "$1" 2>/dev/null | tail -1)"
  printf '%s\n' "${v:--}"
}

# count_flag <n> — 命中次数 ≥1 记 1，否则 0
count_flag() { [ "${1:-0}" -ge 1 ] 2>/dev/null && echo 1 || echo 0; }

# 跑沙箱回归脚本（r2/r3 共用一次结果，避免重复执行）
TEST_LOG="$SCRATCH/runtime-dirs.log"
run_test() {
  if [ ! -s "$TEST_LOG" ]; then
    bash "$TEST" > "$TEST_LOG" 2>&1
    echo "$?" > "$SCRATCH/runtime-dirs.rc"
  fi
  cat "$SCRATCH/runtime-dirs.rc" 2>/dev/null || echo 1
}

# ---------------------------------------------------------------------------
# 行渲染
# ---------------------------------------------------------------------------
row_r1() {
  [ -f "$DEPLOY" ] || { echo "ERROR: missing $DEPLOY" >&2; return 2; }

  local syntax_rc fn_present call_line start_line debug_under rec_chown own_literal
  local before_start

  bash -n "$DEPLOY" >/dev/null 2>&1 && syntax_rc=0 || syntax_rc=1

  fn_present="$(count_flag "$(grep -cE '^ensure_runtime_dirs\(\)' "$DEPLOY" 2>/dev/null || true)")"

  call_line="$(grep -nE '^ensure_runtime_dirs "\$TARGET_DIR" "\$SERVICE"' "$DEPLOY" | head -1 | cut -d: -f1)"
  start_line="$(grep -nE '^sudo systemctl start' "$DEPLOY" | head -1 | cut -d: -f1)"
  if [ -n "$call_line" ] && [ -n "$start_line" ] && [ "$call_line" -lt "$start_line" ]; then
    before_start=1
  else
    before_start=0
  fi

  # debug 的 install 必须落在 `beaconiam|beaconiam-pre)` 分支内（函数体范围内）
  debug_under="$(awk '
    /^ensure_runtime_dirs\(\)/ { infn = 1; next }
    infn && /^}/ { infn = 0 }
    infn && /beaconiam\|beaconiam-pre\)/ { incase = 1; next }
    infn && incase && /target\/debug/ { found = 1 }
    END { print (found ? 1 : 0) }
  ' "$DEPLOY")"

  # 递归 chown 到 TARGET_DIR / $target 的次数（必须为 0：会穿透 symlink 改 release 快照）
  rec_chown="$(grep -cE 'chown[[:space:]]+-R[^#]*(\$TARGET_DIR|\$target|TARGET_DIR)' "$DEPLOY" 2>/dev/null || true)"
  [ -n "$rec_chown" ] || rec_chown=0

  own_literal="$(count_flag "$(grep -cE 'install -d -o deploy -g deploy' "$DEPLOY" 2>/dev/null || true)")"

  printf '%s\n' "$PROV"
  echo "# #3288 R1 — 部署脚本结构与语法（scripts/cadenza/deploy.sh）"
  echo "# call_line=${call_line:-?} start_line=${start_line:-?}（调用必须早于 systemctl start）"
  echo "# debug install 必须位于 beaconiam|beaconiam-pre) 分支内；递归 chown 计数必须为 0"
  emit "R1_SYNTAX_RC=$syntax_rc"
  emit "R1_FN_PRESENT=$fn_present"
  emit "R1_CALL_BEFORE_START=$before_start"
  emit "R1_DEBUG_UNDER_BEACONIAM=$debug_under"
  emit "R1_RECURSIVE_TARGET_CHOWN=$rec_chown"
  emit "R1_OWNER_LITERAL_DEPLOY=$own_literal"
}

row_r2() {
  local test_rc
  test_rc="$(run_test)"

  printf '%s\n' "$PROV"
  echo "# #3288 R2 — 生产入口沙箱行为：deploy.sh --runtime-dirs-only <target> beaconiam"
  echo "# 沙箱测试整体退出码=$test_rc（脚本：$TEST）"
  echo "# install 调用次数应为 3（tmp / target / debug），且每次原始参数含 -o deploy -g deploy"
  emit "R2_RC=$(tok "$TEST_LOG" S1_RC)"
  emit "R2_INSTALL_CALLS=$(tok "$TEST_LOG" S1_INSTALL_CALLS)"
  emit "R2_INSTALL_OWNER_DEPLOY=$(tok "$TEST_LOG" S1_OWNER_ALL)"
  emit "R2_TARGET_DIR_OWNER_OK=$(tok "$TEST_LOG" S1_TARGET_OWNER_OK)"
  emit "R2_TMP_DIR_MODE=$(tok "$TEST_LOG" S1_TMP_MODE)"
  emit "R2_DEBUG_DIR_MODE=$(tok "$TEST_LOG" S1_DEBUG_MODE)"
  emit "R2_SYMLINK_INTACT=$(tok "$TEST_LOG" S1_SYMLINK_INTACT)"
  emit "R2_RELEASE_OWNER_UNCHANGED=$(tok "$TEST_LOG" S1_RELEASE_UNCHANGED)"
}

row_r3() {
  local test_rc
  test_rc="$(run_test)"

  printf '%s\n' "$PROV"
  echo "# #3288 R3 — 负例与幂等（沙箱测试整体退出码=$test_rc）"
  echo "# s2 tuneloop 不建 debug / s3 目标缺失 / s4 目标是 symlink / s5 二次运行 / s6 含空格路径 / s7 缺参"
  emit "R3_TUNELOOP_DEBUG_DIRS=$(tok "$TEST_LOG" S2_DEBUG_DIRS)"
  emit "R3_MISSING_TARGET_RC=$(tok "$TEST_LOG" S3_RC)"
  emit "R3_SYMLINK_TARGET_RC=$(tok "$TEST_LOG" S4_RC)"
  emit "R3_USAGE_RC=$(tok "$TEST_LOG" S7_USAGE_RC)"
  emit "R3_RERUN_RC=$(tok "$TEST_LOG" S5_RC2)"
  emit "R3_SPACE_PATH_RC=$(tok "$TEST_LOG" S6_RC)"
}

row_r4() {
  local sections repair host_sync owner agents_ptr
  [ -f "$DOC" ] || { echo "ERROR: missing $DOC" >&2; return 2; }

  sections="$(grep -c '^## ' "$DOC" 2>/dev/null || true)"
  [ -n "$sections" ] || sections=0
  repair="$(count_flag "$(grep -c -- '--runtime-dirs-only' "$DOC" 2>/dev/null || true)")"
  host_sync="$(count_flag "$(grep -c '/opt/flow/deploy.sh' "$DOC" 2>/dev/null || true)")"
  owner="$(count_flag "$(grep -c 'deploy:deploy' "$DOC" 2>/dev/null || true)")"
  agents_ptr="$(count_flag "$(grep -c 'cadenza-deploy-runtime-dirs\.md' "$AGENTS" 2>/dev/null || true)")"

  printf '%s\n' "$PROV"
  echo "# #3288 R4 — 文档契约（$DOC，二级标题必须恰好 5 节）+ AGENTS.md 指针"
  echo "# 必须包含纠偏命令 --runtime-dirs-only、主机副本 /opt/flow/deploy.sh 同步、属主 deploy:deploy"
  emit "R4_DOC_SECTIONS=$sections"
  emit "R4_DOC_REPAIR_CMD=$repair"
  emit "R4_DOC_HOST_SYNC=$host_sync"
  emit "R4_DOC_OWNER_CONTRACT=$owner"
  emit "R4_AGENTS_POINTER=$agents_ptr"
}

row_out() { # <mode> — 生成该行内容（stdout）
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
    r2) echo "$OUT_DIR/R2-sandbox-beaconiam.txt" ;;
    r3) echo "$OUT_DIR/R3-negative-idempotent.txt" ;;
    r4) echo "$OUT_DIR/R4-docs-and-sync.txt" ;;
  esac
}

# 兄弟产物补齐：让任意单行都能独立对账（否则 verify_lib_finish 会对缺失行判红）。
ensure_siblings() {
  [ "${VERIFY_3288_NO_SIBLING:-0}" = "1" ] && return 0
  local m art
  for m in r1 r2 r3 r4; do
    [ "$m" = "$MODE" ] && continue
    art="$(art_of "$m")"
    [ -s "$art" ] && continue
    ( VERIFY_3288_NO_SIBLING=1 row_out "$m" > "$art" 2>&1 ) || true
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
