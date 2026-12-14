#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3258.sh — evidence runner for #3258
#   维修师分配链路补写 functional role repair_technician（商户直属、去网点化）
#
# 用法：bash scripts/verify-3258.sh <r1..r11|all>
#   r1   docs/evidence/3258/R1-functional-role-client.txt
#        能力写入客户端：服务身份 / 人类管理员身份两条通道；body 含 role_ids+org_id；
#        非法输入（空 org / 空 codes / 未知码）零 HTTP；删除能力路径正确。
#   r2   docs/evidence/3258/R2-assign-technician.txt
#        POST /api/technician-profiles：fn 先于本地档案、恰 1 次；外商户 40003 /
#        重复关联 40900 均零 IAM 调用。
#   r3   docs/evidence/3258/R3-status-sync.txt
#        PUT /api/technician-profiles/:id/status：inactive 删能力（保留 merchant_staff）、
#        active 追加；IAM 失败本地不变；users 镜像收敛。
#   r4   docs/evidence/3258/R4-invite-accept.txt
#        商户级技师邀请接受：关系 STAFF@商户 org + fn repair_technician；不写
#        site_members / merchant_members；网点级技师邀请 400/40002 且零 IAM。
#   r5   docs/evidence/3258/R5-dual-capability.txt
#        员工 + 技师并存：fn 集合恰 {merchant_staff, repair_technician}，不覆盖。
#   r6   docs/evidence/3258/R6-local-derivation.txt
#        本地派生与回填计划按 technician_profiles.status='active' 过滤。
#   r7   docs/evidence/3258/R7-personnel.txt
#        GET /api/admin/personnel 只列 active 技师。
#   r8   docs/evidence/3258/R8-predicate-inventory.txt
#        完成 / 重报 / 查看 / 待接单对商户级技师可达；跨商户网点 403；
#        重报报价归属工单网点。
#   r9   docs/evidence/3258/R9-site-reject.txt
#        5 条网点域入口携带技师码全部 400/40002，零 IAM 写、零本地行。
#   r10  docs/evidence/3258/R10-build.txt
#        `go build ./...` + services/handlers/middleware 三包定向用例
#        （handlers selector 覆盖 `3258|_2405`：被翻转语义的旧用例必须实际执行）。
#   r11  docs/evidence/3258/R11-docs-static.txt
#        文档四节齐备 + 写路径表 5 行 + 坏契约/内联 payload 归零。
#   all  依次跑 r1..r11 两遍（第一遍落全部 artifact，第二遍做合同对账）。
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance 3258`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * token 由用例输出 `#3258 NAME=<int>`，runner 不手写取值。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量测试套件（P20）：只跑 `-run` 定向用例；`go build ./...` 由 R10 承担。
#
# 测试库由**环境**提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3258
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="d79d39ba93f4a1101ea06ccc018f6a0f1c624321"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3214/#3270 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE — 取用例最后一次输出的 `#3258 NAME=<int>`。
pick() {
  local name="$1" file="$2" value
  value="$(grep -oE "#3258 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

# emit_tokens LOGFILE NAME... — 每个 token 从用例观测值写入 artifact。
emit_tokens() {
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "$name" "$value" || MODE_FAIL=1
    [ "$value" = "-1" ] && MODE_FAIL=1
  done
  return 0
}

MODE_FAIL=0

# run_go_test <label> <package> <run-regex> <logfile>
run_go_test() {
  local label="$1" pkg="$2" selector="$3" log="$4"
  test_db_env
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -12
  return $rc
}

# finish_artifact <artifact-path>
finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf '%s\n' "$result_line"
  } > "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:|^VERIFY_HIT|^VERIFY_MANUAL|^VERIFY_MISS=0|^VERIFY_MISMATCH=0' | tail -n 20
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1)
      LOG="$WORK/r1.log"
      run_go_test "R1" ./services 'TestFunctionalRole(Client|ReadBoundaries)3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" ASSIGN_RC ASSIGN_SERVICE_TOKEN_CALLS ASSIGN_USER_TOKEN_CALLS \
        ASSIGN_PATH_OK ASSIGN_BODY_ROLE_IDS ASSIGN_BODY_ORG_ID \
        ASSIGN_EMPTY_ORG_HTTP_CALLS ASSIGN_UNKNOWN_CODE_HTTP_CALLS REMOVE_RC REMOVE_PATH_OK
      finish_artifact "$OUT_DIR/R1-functional-role-client.txt"
      ;;

    r2)
      LOG="$WORK/r2.log"
      run_go_test "R2" ./handlers 'TestTechnicianCreateAssignsFunctionalRole3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" TECH_CREATE_FN_CALLS TECH_CREATE_FN_CODE_OK TECH_CREATE_FN_BEFORE_PROFILE \
        TECH_CREATE_PROFILE_ROWS TECH_CREATE_FOREIGN_USER_REJECTED \
        TECH_CREATE_FOREIGN_IAM_CALLS TECH_CREATE_DUPLICATE_IAM_CALLS
      finish_artifact "$OUT_DIR/R2-assign-technician.txt"
      ;;

    r3)
      LOG="$WORK/r3.log"
      run_go_test "R3" ./handlers 'TestTechnicianStatusSync3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" TECH_STATUS_INACTIVE_REMOVE_CALLS TECH_STATUS_INACTIVE_FN_AFTER \
        TECH_STATUS_STAFF_KEPT TECH_STATUS_ACTIVE_ASSIGN_CALLS \
        TECH_STATUS_IAM_FAIL_LOCAL_UNCHANGED TECH_STATUS_MIRROR_RECONCILED
      finish_artifact "$OUT_DIR/R3-status-sync.txt"
      ;;

    r4)
      LOG="$WORK/r4.log"
      run_go_test "R4" ./handlers 'TestMerchantTechnicianInviteAccept3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" INVITE_BIND_ROLE_IS_STAFF INVITE_BIND_ORG_IS_MERCHANT INVITE_FN_CALLS \
        INVITE_FN_CODE_OK INVITE_SITE_MEMBERS INVITE_MERCHANT_MEMBERS \
        INVITE_TECH_PROFILE_ACTIVE INVITE_TECH_PROFILE_ROWS \
        INVITE_SITE_LEVEL_REJECTED INVITE_SITE_LEVEL_IAM_CALLS
      finish_artifact "$OUT_DIR/R4-invite-accept.txt"
      ;;

    r5)
      LOG="$WORK/r5.log"
      run_go_test "R5" ./handlers 'TestTechnicianDualCapability3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" DUAL_FN_FINAL_COUNT DUAL_HAS_MERCHANT_STAFF DUAL_HAS_REPAIR_TECH DUAL_OVERWRITE
      finish_artifact "$OUT_DIR/R5-dual-capability.txt"
      ;;

    r6)
      LOG="$WORK/r6.log"
      run_go_test "R6" ./handlers 'TestLocalDerivationFiltersInactiveTechnician3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" CACHE_ACTIVE_CANDIDATE_TECH CACHE_INACTIVE_CANDIDATE_TECH \
        CACHE_INACTIVE_PRIMARY_TECH BACKFILL_INACTIVE_TECH_ROWS BACKFILL_ACTIVE_TECH_ROWS
      finish_artifact "$OUT_DIR/R6-local-derivation.txt"
      ;;

    r7)
      LOG="$WORK/r7.log"
      run_go_test "R7" ./handlers 'TestPersonnelFiltersInactiveTechnician3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" PERSONNEL_ACTIVE_TECH_ROWS PERSONNEL_INACTIVE_TECH_ROWS \
        PERSONNEL_ACTIVE_IS_TECHNICIAN PERSONNEL_INACTIVE_IS_TECHNICIAN
      finish_artifact "$OUT_DIR/R7-personnel.txt"
      ;;

    r8)
      LOG="$WORK/r8.log"
      run_go_test "R8" ./handlers 'TestMerchantTechnicianPredicateEntries3258' "$LOG" || MODE_FAIL=1
      # audit Round 2 N3：E5（仪器接手）在 R8 用例内的运行断言（不新增合同 token）。
      info "r8 includes TakeoverRepair assertions: merchant-level 200 / cross-merchant 403"
      emit_tokens "$LOG" REQ_COMPLETE_MERCHANT_TECH_STATUS REQ_REQUOTE_MERCHANT_TECH_STATUS \
        REQ_VIEW_MERCHANT_TECH REQ_PENDING_LIST_HAS_SITE \
        REQ_CROSS_MERCHANT_COMPLETE_STATUS REQ_CROSS_MERCHANT_REQUOTE_STATUS \
        REQ_REQUOTE_SITE_ATTRIBUTED
      finish_artifact "$OUT_DIR/R8-predicate-inventory.txt"
      ;;

    r9)
      LOG="$WORK/r9.log"
      run_go_test "R9" ./handlers 'TestSiteLevelTechnicianWriteRejected3258' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" SITE_TECH_CASES SITE_TECH_REJECTED_40002 \
        SITE_TECH_IAM_CALLS SITE_TECH_LOCAL_ROWS
      finish_artifact "$OUT_DIR/R9-site-reject.txt"
      ;;

    r10)
      BUILD_LOG="$WORK/build.log"
      test_db_env
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$BUILD_LOG" 2>&1
      build_rc=$?
      [ "$build_rc" -ne 0 ] && { tail -n 20 "$BUILD_LOG" | sed 's/^/# build /' | tee -a "$BODY"; MODE_FAIL=1; }

      test_rc=0
      pkgs_ok=0
      # 三包定向用例：services / handlers 跑 #3258 用例，middleware 跑编译冒烟（-run '^$'）。
      # audit Round 2 N1：handlers 的 selector 必须同时覆盖被翻转语义的 `_2405` 用例
      # （旧 selector 只有 `3258`，`staff_invite_2405_test.go` 从未被执行过）。
      SERVICES_SEL='TestFunctionalRole(Client|ReadBoundaries)3258'
      HANDLERS_SEL='3258|_2405'
      run_pkg() {
        local pkg="$1" selector="$2" log="$3"
        (
          cd "$REPO/backend" || exit 2
          heavy go test "$pkg" -run "$selector" -count=1 -v
        ) > "$log" 2>&1
        local rc=$?
        strip_ansi "$log" | tail -3 | sed "s|^|# $pkg |" | tee -a "$BODY"
        if [ "$rc" -eq 0 ]; then
          pkgs_ok=$((pkgs_ok + 1))
        else
          test_rc=1
        fi
      }
      run_pkg ./services "$SERVICES_SEL" "$WORK/r10-services.log"
      run_pkg ./handlers "$HANDLERS_SEL" "$WORK/r10-handlers.log"
      run_pkg ./middleware '^$' "$WORK/r10-middleware.log"

      # `_2405` 的 4 个被翻转用例（merchant_staff / technician / idempotent / site regression）
      # 必须有**实际执行**的 PASS 证据，不能只靠编译覆盖。
      legacy_2405="$(grep -cE '^--- PASS: Test[A-Za-z]*_2405' "$WORK/r10-handlers.log" 2>/dev/null || true)"
      legacy_2405="${legacy_2405:-0}"
      info "r10 selectors: services=$SERVICES_SEL handlers=$HANDLERS_SEL middleware=^$"
      info "r10 _2405 executed and passed: $legacy_2405"
      [ "$legacy_2405" -ge 4 ] || MODE_FAIL=1

      emit BUILD_RC "$build_rc" || MODE_FAIL=1
      emit TEST_RC "$test_rc" || MODE_FAIL=1
      emit TEST_PKGS "$pkgs_ok" || MODE_FAIL=1

      [ "$build_rc" = "0" ] || MODE_FAIL=1
      [ "$test_rc" = "0" ] || MODE_FAIL=1
      [ "$pkgs_ok" = "3" ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R10-build.txt"
      ;;

    r11)
      DOC="docs/ops/technician-identity.md"
      sections=0
      if [ -r "$DOC" ]; then
        # 四节必须齐备且按序出现（身份三层 → 写路径 → 判定入口 → 存量纠偏）。
        sections="$(awk '
          /^## 身份三层/ { a = NR }
          /^## 写路径/   { b = NR }
          /^## 判定入口/ { c = NR }
          /^## 存量纠偏/ { d = NR }
          END { print (a && b && c && d && a < b && b < c && c < d) ? 4 : 0 }
        ' "$DOC")"
      fi
      write_rows=0
      if [ -r "$DOC" ]; then
        write_rows="$(awk '
          /^## 写路径/ { insec = 1; next }
          /^## / { insec = 0 }
          insec && /^\|/ {
            line = $0
            sub(/^[[:space:]]*\|/, "", line)
            if (line ~ /^[[:space:]]*#/) next
            if (line ~ /^[[:space:]]*[-: |]+$/) next
            if (line ~ /^[[:space:]]*入口/) next
            n++
          }
          END { print n + 0 }
        ' "$DOC")"
      fi

      broken_tmpl=0
      while IFS= read -r hit; do
        [ -n "$hit" ] || continue
        case "$hit" in
          *AssignRoleTemplateToUserWithToken*) continue ;;
          *) broken_tmpl=$((broken_tmpl + 1)) ;;
        esac
      done <<< "$(grep -rn 'AssignRoleTemplateToUser(' backend --include='*.go' 2>/dev/null || true)"

      inline_write="$(grep -rn '"role_ids"' backend/handlers --include='*.go' 2>/dev/null | grep -v '_test\.go' | wc -l | tr -d ' ')"

      info "doc=$DOC sections=$sections write_rows=$write_rows broken_template=$broken_tmpl inline_handler_write=$inline_write"
      emit DOC_TECH_IDENTITY_SECTIONS "$sections" || MODE_FAIL=1
      emit DOC_WRITE_PATH_ROWS "$write_rows" || MODE_FAIL=1
      emit SCAN_BROKEN_TEMPLATE_API "$broken_tmpl" || MODE_FAIL=1
      emit SCAN_HANDLER_INLINE_TECH_WRITE "${inline_write:-1}" || MODE_FAIL=1

      [ "$sections" = "4" ] || MODE_FAIL=1
      [ "$write_rows" = "5" ] || MODE_FAIL=1
      [ "$broken_tmpl" = "0" ] || MODE_FAIL=1
      [ "${inline_write:-1}" = "0" ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R11-docs-static.txt"
      ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4 r5 r6 r7 r8 r9 r10 r11; do
      printf '=== pass %s mode %s ===\n' "$pass" "$mode"
      MODE="$mode"
      run_mode || [ "$pass" = "1" ] || overall=1
    done
  done
  # 第二遍全绿才算通过（第一遍只负责把 artifact 落盘）。
  if [ "$overall" = "0" ]; then
    echo "ALL_MODES: PASS"
    exit 0
  fi
  echo "ALL_MODES: FAIL"
  exit 1
fi

run_mode
exit $?
