#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3356.sh — 证据执行器（#3356 handlers 测试的本地 IAM 依赖）
#
# 用法：bash scripts/verify-3356.sh <r1|r2|r3|r4|r5|r6|r7|selfcheck>   # 产物写 stdout
#   bash scripts/verify-3356.sh r1 > docs/evidence/3356/R1.txt 2>&1
#
#   r1  R1.txt  hermetic fake IAM 夹具：go build ./... + 端点表 6 行全命中 + 未知端点 404
#   r2  R2.txt  技师档案 5 条用例（ambient IAM 归零）
#   r3  R3.txt  成员多角色 + 邀请标签 + site_admin 反向守卫（ambient IAM 归零）
#   r4  R4.txt  人脸审结（#3298 契约）+ 缺字段仍 400
#   r5  R5.txt  所有权转让本地同步失败（固定文案 / 零内部标识泄漏）
#   r6  R6.txt  9 条用例聚合：ambient 为空 / ambient 指向死端口 各 9 PASS
#   r7  R7.txt  中英文档齐备 + 标题数对齐 + 相对链接可达
#   selfcheck   只验接线（provenance + 合同对账），不跑重命令
#
# #3046：验收 token 的唯一来源是 plan 的 `## Evidence Contract`；本脚本
# `. scripts/verify-lib.sh`，产物首行 `verify_lib_provenance`、末行
# `verify_lib_finish`（自动对账整张合同）。
#
# provenance 的 `dirty` 取自 generation 时刻的 tracked 改动：直接重定向到
# `docs/evidence/...`（tracked）会让该文件在被截断的瞬间就构成 dirty=true。
# 因此正式证据按「先写 tmp 暂存目录（`VERIFY_DIR_3356=<base>`，
# `<base>/docs/evidence/3356/...`），全部 PASS 后再拷回 `docs/evidence/3356/`」生成。
#
# 重命令统一经 host 锁（AGENTS #2651）：`$HOME/.config/opencode/scripts/heavy-run.sh`。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$ROOT/scripts/go-test-guard.sh"

ISSUE=3356
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|selfcheck) ;;
  *)
    echo "usage: bash scripts/verify-3356.sh r1|r2|r3|r4|r5|r6|r7|selfcheck" >&2
    exit 2
    ;;
esac

# 真实 PG 夹具（与 #2643 / #2949 / #3299 同口径）；缺库必须红，不得 SKIP。
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3356}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
unset TUNELOOP_TEST_ALLOW_SKIP

# ambient IAM 归零：godotenv 不覆盖已存在的键，因此必须显式导出空值
# （只 unset 会被 backend/.env 重新填上；只导出其一会回落到下一个）。
export BEACONIAM_INTERNAL_URL=
export BEACONIAM_EXTERNAL_URL=
export IAM_URL=

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
BACKEND="$ROOT/backend"

# run_heavy <dir> <cmd...> — 单条重命令经 host 锁；缺失 wrapper 时直跑。
# 注意：heavy-lock.sh 的 `--dir` 是**锁目录**，不是工作目录；cwd 必须在子 shell 里切。
run_heavy() {
  local dir="$1"
  shift
  if [ -x "$HEAVY_RUN" ]; then
    ( cd "$dir" && "$HEAVY_RUN" --scope host -- "$@" )
  else
    ( cd "$dir" && "$@" )
  fi
}

emit() { verify_lib_emit "$1"; }

# val <log> <ERE with exactly one capture group> — 最后一条命中的捕获组；缺失 "-"。
val() {
  local v
  v="$(grep -oE "$2" "$1" 2>/dev/null | tail -1 | sed -E "s/^$2\$/\1/")"
  printf '%s\n' "${v:--}"
}

count_passed() { grep -cE '^--- PASS: ' "$1" 2>/dev/null || true; }
count_failed() { grep -cE '^--- FAIL: ' "$1" 2>/dev/null || true; }

# 9 条用例的聚合选择器（R6；与 Issue body 中的失败集逐字一致）。
NINE_TESTS_RE='^(TestConflictCopy2729_TechnicianDuplicate|TestFaceApproveNoDuplicateSecondDoc3328|TestInviteNotificationLabels3061|TestTechnicianProfile_AuditTrail2059|TestTechnicianProfile_CRUD|TestTechnicianProfile_PublicListAndGet|TestTechnicianProfile_PublicList_HidesUnactivatedUser_2228|TestTransferOwnershipLocalSyncSanitized_2592|TestUpdateMemberRole_MultiRoleKept_2475)$'

# run_handlers <log> <regex> — 跑 handlers 定向用例（-v），返回测试退出码。
run_handlers() {
  local log="$1"
  local re="$2"
  run_heavy "$BACKEND" go test ./handlers -run "$re" -count=1 -v > "$log" 2>&1
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4/r5/r6/r7)"
  bash "$ROOT/scripts/contract-tokens.sh" --plan "docs/evidence/$ISSUE/plan.md" --issue "$ISSUE" --checklist
  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
  exit $?
fi

mkdir -p "$ROOT/tmp" || exit 2

# ---------------------------------------------------------------------------
# R1：fake IAM 夹具可用 + 编译冒烟
# ---------------------------------------------------------------------------
row_r1() {
  local build_log="$ROOT/tmp/verify-$ISSUE-r1-build.log"
  local log="$ROOT/tmp/verify-$ISSUE-r1.log"

  run_heavy "$BACKEND" go build ./... > "$build_log" 2>&1
  local build_rc=$?
  run_heavy "$BACKEND" go test ./handlers/testfixtures -run '^TestFakeIAMFixture3356$' -count=1 -v > "$log" 2>&1
  local test_rc=$?

  local build_ok=0
  [ "$build_rc" = "0" ] && build_ok=1

  printf '%s\n' "$PROV"
  echo "# hermetic fake IAM 夹具（go build ./... rc=$build_rc；go test ./handlers/testfixtures -run '^TestFakeIAMFixture3356\$' rc=$test_rc）"
  echo "# 断言：6 个端点全部命中真实客户端调用；未知端点必须 404 且进入 Unhandled()（负例）"
  emit "GO_BUILD_OK=$build_ok"
  emit "FAKE_IAM_TOKEN_OK=$(val "$log" 'FAKE_IAM_TOKEN_OK=([0-9]+)')"
  emit "FAKE_IAM_ENDPOINTS_HIT=$(val "$log" 'FAKE_IAM_ENDPOINTS_HIT=([0-9]+)')"
  emit "FAKE_IAM_UNKNOWN_HTTP=$(val "$log" 'FAKE_IAM_UNKNOWN_HTTP=([0-9]+)')"
  emit "FAKE_IAM_UNHANDLED=$(val "$log" 'FAKE_IAM_UNHANDLED=([0-9]+)')"

  if ! gtg_verify_log "$log" "r1-fixture"; then
    echo "# go-test-guard: r1 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r1.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

# ---------------------------------------------------------------------------
# R2：技师档案 5 条用例（含 caller token）
# ---------------------------------------------------------------------------
row_r2() {
  local log="$ROOT/tmp/verify-$ISSUE-r2.log"
  run_handlers "$log" '^(TestTechnicianProfile_CRUD|TestTechnicianProfile_PublicListAndGet|TestTechnicianProfile_PublicList_HidesUnactivatedUser_2228|TestTechnicianProfile_AuditTrail2059|TestConflictCopy2729_TechnicianDuplicate)$'
  local test_rc=$?

  local pass fail ambient
  pass="$(count_passed "$log")"
  fail="$(count_failed "$log")"
  ambient="$(env | grep -cE '^(BEACONIAM_INTERNAL_URL|BEACONIAM_EXTERNAL_URL|IAM_URL)=.+$' || true)"

  printf '%s\n' "$PROV"
  echo "# 技师档案 5 条用例（fake IAM + caller token；ambient IAM 显式归零；rc test=$test_rc）"
  echo "# 负例：ambient 非空时 AMBIENT_IAM_ENV 必须不为 0（脚本必须导出空值，只 unset 无效）"
  emit "TECH_PROFILE_PASS=${pass:-0}"
  emit "TECH_PROFILE_FAIL=${fail:-0}"
  emit "AMBIENT_IAM_ENV=${ambient:-0}"

  if ! gtg_verify_log "$log" "r2-technician-profile"; then
    echo "# go-test-guard: r2 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r2.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

# ---------------------------------------------------------------------------
# R3：成员多角色 + 邀请标签 + site_admin 反向守卫
# ---------------------------------------------------------------------------
row_r3() {
  local log="$ROOT/tmp/verify-$ISSUE-r3.log"
  run_handlers "$log" '^(TestUpdateMemberRole_MultiRoleKept_2475|TestInviteNotificationLabels3061|TestBindMigration2879_SiteAdminDoor)$'
  local test_rc=$?

  printf '%s\n' "$PROV"
  echo "# 成员多角色 / 邀请标签 / site_admin 门控（ambient IAM 归零；rc test=$test_rc）"
  echo "# 负例：site_admin 直发邀请必须 403/40301（BIND_SEND_INVITE_SA_HTTP），不得被夹具或 actor 改宽"
  emit "MULTIROLE_HTTP=$(val "$log" '\bSTATUS=([0-9]+)')"
  emit "NOTIF_APPLY_OK=$(val "$log" 'NOTIF_APPLY_OK=([0-9]+)')"
  emit "NOTIF_SEND_OK=$(val "$log" 'NOTIF_SEND_OK=([0-9]+)')"
  emit "SITE_ADMIN_SEND_HTTP=$(val "$log" 'BIND_SEND_INVITE_SA_HTTP=([0-9]+)')"

  if ! gtg_verify_log "$log" "r3-member-invite"; then
    echo "# go-test-guard: r3 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r3.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

# ---------------------------------------------------------------------------
# R4：人脸审结（#3298 契约）
# ---------------------------------------------------------------------------
row_r4() {
  local log="$ROOT/tmp/verify-$ISSUE-r4.log"
  run_handlers "$log" '^(TestFaceApproveNoDuplicateSecondDoc3328|TestFaceReviewNameCheck_ApproveRequiresConfirm_3298)$'
  local test_rc=$?

  printf '%s\n' "$PROV"
  echo "# 人脸审结 approve（补 name_matches_id_card=true）+ 缺字段仍 400（rc test=$test_rc）"
  echo "# 负例：R1_MISSING_CONFIRM_COLLECTED_400 必须是 1（后端校验不得被夹具放宽）"
  emit "FACE_APPROVE_HTTP=$(val "$log" 'R4_APPROVE_HTTP=([0-9]+)')"
  emit "SECOND_DOC_PENDING=$(val "$log" 'R4_SECOND_DOC_PENDING=([0-9]+)')"
  emit "R1_MISSING_CONFIRM_COLLECTED_400=$(val "$log" 'R1_MISSING_CONFIRM_COLLECTED_400=([0-9]+)')"

  if ! gtg_verify_log "$log" "r4-face-review"; then
    echo "# go-test-guard: r4 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r4.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

# ---------------------------------------------------------------------------
# R5：所有权转让本地同步失败（固定文案 / 零泄漏）
# ---------------------------------------------------------------------------
row_r5() {
  local log="$ROOT/tmp/verify-$ISSUE-r5.log"
  run_handlers "$log" '^TestTransferOwnershipLocalSyncSanitized_2592$'
  local test_rc=$?

  # 该用例固定输出一行 `SITE=merchant_member.go:916 STATUS=… CODE=… LEAK=0 …`。
  local status code leak
  status="$(val "$log" 'SITE=merchant_member\.go:[0-9]+ STATUS=([0-9]+)')"
  code="$(val "$log" 'CODE=([0-9]+)')"
  leak="$(val "$log" 'LEAK=([0-9]+)')"

  printf '%s\n' "$PROV"
  echo "# 所有权转让：IAM 已提交但本地事务回滚（注入 merchant_members 更新失败；rc test=$test_rc）"
  echo "# 负例：响应体不得含 sentinel2592 / rows= / 内部 UUID（LEAK 必须是 0）"
  emit "TRANSFER_SYNC_HTTP=$status"
  emit "TRANSFER_SYNC_CODE=$code"
  emit "TRANSFER_SYNC_LEAK=$leak"

  if ! gtg_verify_log "$log" "r5-transfer-sync"; then
    echo "# go-test-guard: r5 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r5.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

# ---------------------------------------------------------------------------
# R6：9 条用例聚合（ambient 为空 / ambient 指向死端口）
# ---------------------------------------------------------------------------
row_r6() {
  local log_empty="$ROOT/tmp/verify-$ISSUE-r6-empty.log"
  local log_dead="$ROOT/tmp/verify-$ISSUE-r6-dead.log"

  run_handlers "$log_empty" "$NINE_TESTS_RE"
  local rc_empty=$?
  # 负例：ambient 指向死端口（连不上）时仍必须 9 PASS —— 证明夹具不读 ambient。
  ( export IAM_URL=http://127.0.0.1:1; run_handlers "$log_dead" "$NINE_TESTS_RE" )
  local rc_dead=$?

  local pass fail dead_pass
  pass="$(count_passed "$log_empty")"
  fail="$(count_failed "$log_empty")"
  dead_pass="$(count_passed "$log_dead")"

  printf '%s\n' "$PROV"
  echo "# 9 条用例聚合：ambient IAM 空（rc=$rc_empty）/ ambient 指向死端口 IAM_URL=http://127.0.0.1:1（rc=$rc_dead）"
  echo "# 负例：任一用例在死 ambient 下失败（DEAD_AMBIENT_PASS < 9）即判红，说明夹具仍依赖 ambient"
  emit "NINE_TESTS_PASS=${pass:-0}"
  emit "NINE_TESTS_FAIL=${fail:-0}"
  emit "DEAD_AMBIENT_PASS=${dead_pass:-0}"

  if ! gtg_verify_log "$log_empty" "r6-nine-empty"; then
    echo "# go-test-guard: r6(empty) 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r6-empty.log）"
  fi
  if ! gtg_verify_log "$log_dead" "r6-nine-dead"; then
    echo "# go-test-guard: r6(dead-ambient) 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r6-dead.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

# ---------------------------------------------------------------------------
# R7：中英文档齐备 + 标题数对齐 + 相对链接可达
# ---------------------------------------------------------------------------
row_r7() {
  local zh="docs/ops/test-iam-fixture.md"
  local en="docs/en/ops/test-iam-fixture.md"

  local zh_ok=0 en_ok=0 parity=0
  [ -s "$zh" ] && zh_ok=1
  [ -s "$en" ] && en_ok=1

  # 标题数对齐：两级标题的数量必须一致（中英标题文本必然不同，因此比对结构而非文本）。
  local zh_h2 en_h2 zh_h3 en_h3
  zh_h2="$(grep -cE '^## ' "$zh" 2>/dev/null || true)"
  en_h2="$(grep -cE '^## ' "$en" 2>/dev/null || true)"
  zh_h3="$(grep -cE '^### ' "$zh" 2>/dev/null || true)"
  en_h3="$(grep -cE '^### ' "$en" 2>/dev/null || true)"
  if [ "$zh_h2" = "$en_h2" ] && [ "$zh_h3" = "$en_h3" ] && [ "${zh_h2:-0}" -ge 5 ]; then
    parity=1
  fi

  # 相对链接：文档里以 `docs/...` 形式引用的路径必须存在。
  local broken=0 path
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    [ -e "$path" ] || broken=$((broken + 1))
  done <<< "$(grep -ohE 'docs/(en/)?[A-Za-z0-9_./-]+\.md' "$zh" "$en" 2>/dev/null | sort -u)"

  printf '%s\n' "$PROV"
  echo "# 中英文档（$zh / $en）：存在性 + 标题数对齐（## $zh_h2/$en_h2，### $zh_h3/$en_h3）+ 相对链接可达"
  echo "# 负例：任一文档缺失或标题数不一致、或引用路径不存在 → 对应 token 为 0"
  emit "DOC_ZH_OK=$zh_ok"
  emit "DOC_EN_OK=$en_ok"
  emit "DOC_HEADING_PARITY=$parity"
  emit "DOC_LINK_BROKEN=$broken"

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3356:+--dir "$VERIFY_DIR_3356"}
}

row_"$MODE"
exit $?
