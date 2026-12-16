#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2679.sh — Evidence Contract 执行器（#2679 人员管理页内联创建维修师）。
#
# 用法：bash scripts/verify-2679.sh <r1|r2|r3|r4|r5|r6|r7>
#
#   r1 → docs/evidence/2679/R1-staff-entry.txt          /staff「创建维修师」入口 + 门控 + 共享件挂载
#   r2 → docs/evidence/2679/R2-single-implementation.txt 两页复用同一共享件，无第二套实现
#   r3 → docs/evidence/2679/R3-single-endpoint.txt       提交只走 staffApi.createUser → POST /users
#   r4 → docs/evidence/2679/R4-go-integration.txt        Go 集成：一次建 users + 技师档案；409/40900 无半态
#   r5 → docs/evidence/2679/R5-form-conflict.txt         40900 走 FormConflictAlert 持久提示，无裸常量
#   r6 → docs/evidence/2679/R6-build-lint.txt            vite build + eslint（三文件）
#   r7 → docs/evidence/2679/R7-uidoc-sync.txt            ui.md §3.10.2 创建用户小节口径同步
#
# 每份产物首行为 provenance（pre-ready P14 消费）：
#   # build=1.0.<short> # commit=<full> # dirty=<true|false>
# commit 锚定本单最新 `fix(issue-2679)` 提交，因此证据提交（docs(evidence)）后重跑仍指向同一源码。
#
# 重命令（go test / npm build / npx eslint）统一走 ~/.config/opencode/scripts/heavy-run.sh 的 host 锁；
# 本脚本自身不持锁。R4 测试库为一次性 PostgreSQL（127.0.0.1:15433，见 scripts/lib-2341-env.sh），
# **不使用** dev 的 jobmaster-postgres。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="cb7fe7b153904a7311f75c5a47927129cf64fcda"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROW="${1:-}"
case "$ROW" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *) echo "usage: $0 r1|r2|r3|r4|r5|r6|r7" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

export PATH="/usr/local/go/bin:$PATH"

# 一次性测试库口径（#2341）：与 dev 库隔离，禁止指向 jobmaster-postgres。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2679}"

# go 构建临时目录：项目 tmp/ 可能落在小容量 tmpfs 上（link 会 ENOSPC）。
free_mb() { df -Pm "$1" 2>/dev/null | awk 'NR==2 {print $4}'; }
mkdir -p "$ROOT/tmp" 2>/dev/null || true
if [ -n "${TMPDIR:-}" ] && [ "${TMPDIR}" != "/tmp" ]; then
  : # 调用方显式指定，尊重之
elif [ "$(free_mb "$ROOT/tmp")" -ge 5000 ] 2>/dev/null; then
  export TMPDIR="$ROOT/tmp/gobuild"
else
  export TMPDIR="${HOME}/buildtmp/tmp"
  echo "WARN:TMPDIR_FALLBACK=$TMPDIR（项目 tmp 可用空间 < 5GB，go link 会 ENOSPC；可用 TMPDIR=... 覆盖）" >&2
fi
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" 2>/dev/null || true

FIX_SHA="${FIX_SHA:-$FIX_COMMIT_PIN}"
ANCHOR_SHA="${FIX_COMMIT:-${FIX_SHA:-$(git rev-parse HEAD)}}"
SHORT_SHA="$(git rev-parse --short "$ANCHOR_SHA")"
BUILD="1.0.${SHORT_SHA}"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ':!docs/evidence' ':!tmp')" ]; then
  DIRTY=true
fi
echo "# build=${BUILD} # commit=${ANCHOR_SHA} # dirty=${DIRTY}"

fail() { echo "FAIL(${ROW}): $*" >&2; exit 1; }

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
heavy() {
  if [ -x "$HEAVY" ]; then
    bash "$HEAVY" -- "$@"
  else
    "$@"
  fi
}

# assert_tokens <log> <expected line>...：逐行精确匹配（避免 R4_HTTP=200 命中 2000）
assert_tokens() {
  local log="$1"; shift
  local tok
  for tok in "$@"; do
    grep -qxF -- "$tok" "$log" || { echo "--- log tail ---"; tail -30 "$log"; fail "missing expected token '$tok'"; }
  done
  echo "TOKENS_OK=$#"
}

# need <token> <pattern> <file>：文件必须含固定串
need() {
  local token="$1" pattern="$2" file="$3"
  grep -qF -- "$pattern" "$file" || fail "${token} 断言失败：$file 缺少 '$pattern'"
  echo "${token}=1"
}

# forbid <token> <pattern> <file>：文件不得含固定串
forbid() {
  local token="$1" pattern="$2" file="$3"
  if grep -qF -- "$pattern" "$file"; then
    grep -nF -- "$pattern" "$file" >&2 || true
    fail "${token} 断言失败：$file 出现禁用串 '$pattern'"
  fi
  echo "${token}=1"
}

SM="frontend-pc/src/pages/StaffManagement.jsx"
DM="frontend-pc/src/pages/DirectMemberManagement.jsx"
MODAL="frontend-pc/src/components/CreateTechnicianModal.jsx"
API="frontend-pc/src/services/api.js"
UIDOC="docs/spec/ui/ui.md"

case "$ROW" in
  r1)
    echo "== R1 /staff「创建维修师」入口：角色门控 + 权限门控 + 共享件挂载 =="
    [ -f "$SM" ] || fail "缺少 $SM"

    # D1 门控口径（唯一权威）：techRoleAllowed = merchant_admin || system_admin
    need R1_MERCHANT_BRANCH "const techRoleAllowed = isMerchantAdmin || businessRole === 'system_admin'" "$SM"
    need R1_SYSTEM_ADMIN_BRANCH "businessRole === 'system_admin'" "$SM"
    need R1_PERM_GATE "hasCusPerm('instrument:update')" "$SM"
    need R1_SYSTEM_BYPASS "isSystemLevelRole({ businessRole })" "$SM"
    need R1_GATE_EXPR "const canCreateTechnician = techRoleAllowed && techPermAllowed" "$SM"

    # 按钮唯一且渲染在门控块内（负例：出现未门控的同名按钮 → FAIL）
    GATE_LINE="$(grep -nF '{canCreateTechnician && (' "$SM" | head -1 | cut -d: -f1)"
    [ -n "$GATE_LINE" ] || fail "缺少 {canCreateTechnician && ( 门控块"
    LABEL_LINE="$(grep -nE '^[[:space:]]*创建维修师[[:space:]]*$' "$SM" | head -1 | cut -d: -f1)"
    LABEL_COUNT="$(grep -cE '^[[:space:]]*创建维修师[[:space:]]*$' "$SM" || true)"
    [ "$LABEL_COUNT" = "1" ] || fail "「创建维修师」按钮标签应恰好 1 处，实际 ${LABEL_COUNT}"
    [ -n "$LABEL_LINE" ] || fail "未找到「创建维修师」按钮标签"
    [ "$LABEL_LINE" -gt "$GATE_LINE" ] || fail "「创建维修师」按钮出现在门控块之前（未门控）"
    [ "$LABEL_LINE" -le "$((GATE_LINE + 6))" ] || fail "「创建维修师」按钮不在 {canCreateTechnician && ( 门控块内"
    grep -qF 'setTechOpen(true)' "$SM" || fail "按钮未绑定 setTechOpen(true)"
    echo "R1_GATED_BUTTON=1"

    need R1_MODAL_MOUNT "<CreateTechnicianModal" "$SM"
    need R1_MODAL_IMPORT "import CreateTechnicianModal from '../components/CreateTechnicianModal'" "$SM"
    echo "R1_OK"
    ;;

  r2)
    echo "== R2 两页复用同一共享件（无第二套实现） =="
    PAYLOAD_FILES="$(grep -rlF "user_type: 'repair_technician'" frontend-pc/src | wc -l | tr -d ' ')"
    [ "$PAYLOAD_FILES" = "1" ] || {
      grep -rnF "user_type: 'repair_technician'" frontend-pc/src >&2 || true
      fail "repair_technician 创建载荷应只存在于 1 个文件，实际 ${PAYLOAD_FILES}"
    }
    echo "R2_PAYLOAD_FILE_COUNT=${PAYLOAD_FILES}"

    need R2_STAFF_IMPORT "import CreateTechnicianModal from '../components/CreateTechnicianModal'" "$SM"
    need R2_DIRECT_IMPORT "import CreateTechnicianModal from '../components/CreateTechnicianModal'" "$DM"
    need R2_STAFF_MOUNT "<CreateTechnicianModal" "$SM"
    need R2_DIRECT_MOUNT "<CreateTechnicianModal" "$DM"
    forbid R2_NO_SECOND_HANDLER "handleCreateTech" "$DM"
    grep -rqF "handleCreateTech" frontend-pc/src && fail "全仓仍存在 handleCreateTech（第二套实现回流）" || true
    echo "R2_OK"
    ;;

  r3)
    echo "== R3 提交只调一个端点（POST /users），不要求先建用户再绑档案 =="
    CALLS="$(grep -vE '^[[:space:]]*//' "$MODAL" | grep -cF 'staffApi.createUser(' || true)"
    [ "$CALLS" = "1" ] || fail "共享件内 staffApi.createUser 调用（排除注释）应恰好 1 处，实际 ${CALLS}"
    echo "R3_CREATE_USER_CALLS=${CALLS}"

    need R3_CREATE_USER_POST_USERS "createUser: (data) => api.post('/users', data)," "$API"
    forbid R3_NO_TECHNICIAN_CREATE "technicianApi.create(" "$MODAL"
    forbid R3_NO_USER_ID_FIELD "name=\"user_id\"" "$MODAL"
    forbid R3_NO_USER_ID_PAYLOAD "user_id:" "$MODAL"
    echo "R3_OK"
    ;;

  r4)
    echo "== R4 Go 集成：一次建 users + technician_profiles；用户名冲突 409/40900 无半态 =="
    # shellcheck source=scripts/lib-2341-env.sh
    source "$ROOT/scripts/lib-2341-env.sh"
    require_pg || fail "一次性 PostgreSQL 不可达（$POSTGRES_HOST:$POSTGRES_PORT）——R4 不可采集"
    LOG="$ROOT/tmp/verify-2679-r4.log"
    TEST_NAME="TestCreateTechnician2679_UserAndProfileThenUsernameConflictNoHalfState"
    ( cd backend && heavy go test ./handlers -run "^${TEST_NAME}$" -count=1 -v ) > "$LOG" 2>&1
    GO_RC=$?
    grep -E '^R4_[A-Z_]+=' "$LOG" || true
    if [ "$GO_RC" -ne 0 ]; then
      echo "--- go test tail ---"
      tail -40 "$LOG"
      fail "go test ./handlers -run ^${TEST_NAME}$ exit=${GO_RC}"
    fi
    grep -qE '^--- SKIP' "$LOG" && fail "用例被 SKIP（不允许跳过交付）"
    assert_tokens "$LOG" \
      "R4_HTTP=200" \
      "R4_TECH_PROFILE_ID=1" \
      "R4_USER_ROWS=1" \
      "R4_PROFILE_ROWS=1" \
      "R4_CONFLICT_HTTP=409" \
      "R4_CONFLICT_CODE=40900" \
      "R4_USERS_UNCHANGED=1" \
      "R4_PROFILES_UNCHANGED=1" \
      "R4_DUP_USERNAME_ROWS=1"
    echo "GO_TEST_EXIT=${GO_RC}"
    echo "R4_OK"
    ;;

  r5)
    echo "== R5 40900 表单内持久提示（FormConflictAlert），无 toast / 无裸常量兜底 =="
    need R5_FORM_CONFLICT_ALERT "<FormConflictAlert text={conflict}" "$MODAL"
    need R5_CONFLICT_IN_STATE "const [conflict, setConflict] = useState('')" "$MODAL"
    need R5_CLEAR_ON_INPUT "if (conflict) setConflict('')" "$MODAL"

    # 提交开始即清空：setConflict('') 必须紧跟 setCreating(true)
    CREATE_LINE="$(grep -nF 'setCreating(true)' "$MODAL" | head -1 | cut -d: -f1)"
    CLEAR_LINE="$(grep -nF "setConflict('') // #2480 D8：提交开始即清空陈旧冲突提示" "$MODAL" | head -1 | cut -d: -f1)"
    [ -n "$CREATE_LINE" ] && [ -n "$CLEAR_LINE" ] || fail "缺少 setCreating(true) / 提交清空冲突"
    [ "$CLEAR_LINE" -gt "$CREATE_LINE" ] || fail "提交开始未清空陈旧冲突"
    echo "R5_CLEAR_ON_SUBMIT=1"

    # 冲突分支：写 state、不得 message.error/toast、不得 setTimeout 降级
    CONFLICT_BLOCK="$(awk '/} else if \(isBusinessCorrectableConflict\(resp\)\) \{/{flag=1} flag{print} /^      \} else \{/{if(flag){exit}}' "$MODAL")"
    printf '%s' "$CONFLICT_BLOCK" | grep -qF 'setConflict(conflictText(resp,' || fail "冲突分支未写入 conflict state"
    printf '%s' "$CONFLICT_BLOCK" | grep -qF 'message.error' && fail "冲突分支退化为 toast（message.error）" 
    forbid R5_NO_CONFLICT_TOAST "setTimeout" "$MODAL"

    need R5_USER_FACING_ERROR "userFacingErrorMessage(err," "$MODAL"
    need R5_RESOLVE_ERROR "resolveErrorMessage(resp," "$MODAL"
    forbid R5_NO_RAW_FALLBACK "message.error(resp.message ||" "$MODAL"
    forbid R5_NO_RAW_FALLBACK_ERR "message.error(err" "$MODAL"

    # #2679（Round 2）：创建成功后必须关闭创建对话框（`/staff/direct` 抽取前内联实现成功后即
    # `setTechOpen(false)`；抽取共享件不得静默改变该行为）。负例：成功分支只剩 resetForm() + 无关闭。
    SUCCESS_LINE="$(grep -nF 'if (onCreated) onCreated(resp.data)' "$MODAL" | head -1 | cut -d: -f1)"
    CLOSE_CALL_LINE="$(grep -nE '^[[:space:]]+closeDialog\(\)$' "$MODAL" | head -1 | cut -d: -f1)"
    [ -n "$SUCCESS_LINE" ] && [ -n "$CLOSE_CALL_LINE" ] || fail "成功分支缺少 onCreated 或 closeDialog() 调用（成功后不关闭对话框）"
    [ "$CLOSE_CALL_LINE" -gt "$SUCCESS_LINE" ] || fail "closeDialog() 必须在成功分支的 onCreated 之后调用"
    [ "$CLOSE_CALL_LINE" -le "$((SUCCESS_LINE + 3))" ] || fail "closeDialog() 不在成功分支内（成功路径未关闭对话框）"
    need R5_CLOSE_DELEGATES "if (onCancel) onCancel()" "$MODAL"
    echo "R5_CLOSE_ON_SUCCESS=1"
    echo "R5_OK"
    ;;

  r6)
    echo "== R6 frontend-pc 构建 + eslint（三文件） =="
    [ -d frontend-pc/node_modules ] || fail "frontend-pc/node_modules 缺失（无法构建）"
    BUILD_LOG="$ROOT/tmp/verify-2679-r6-build.log"
    ( cd frontend-pc && heavy npm run build ) > "$BUILD_LOG" 2>&1
    BUILD_RC=$?
    tail -6 "$BUILD_LOG"
    echo "BUILD_EXIT=${BUILD_RC}"

    LINT_LOG="$ROOT/tmp/verify-2679-r6-eslint.log"
    ( cd frontend-pc && heavy npx eslint src/components/CreateTechnicianModal.jsx src/pages/StaffManagement.jsx src/pages/DirectMemberManagement.jsx ) > "$LINT_LOG" 2>&1
    LINT_RC=$?
    cat "$LINT_LOG"
    echo "ESLINT_EXIT=${LINT_RC}"

    ESLINT_ERRORS="$(grep -oE '[0-9]+ error' "$LINT_LOG" | head -1 | awk '{print $1}')"
    [ -n "$ESLINT_ERRORS" ] || ESLINT_ERRORS=0
    echo "ESLINT_ERRORS=${ESLINT_ERRORS}"
    NO_UNDEF="$(grep -c 'no-undef' "$LINT_LOG" || true)"
    echo "NO_UNDEF=${NO_UNDEF}"

    [ "$BUILD_RC" = "0" ] || { tail -30 "$BUILD_LOG" >&2; fail "npm run build exit=${BUILD_RC}"; }
    [ "$LINT_RC" = "0" ] || fail "eslint exit=${LINT_RC}"
    [ "$ESLINT_ERRORS" = "0" ] || fail "eslint error=${ESLINT_ERRORS}"
    [ "$NO_UNDEF" = "0" ] || fail "eslint 存在 no-undef"
    echo "R6_OK"
    ;;

  r7)
    echo "== R7 ui.md §3.10.2「人员管理·创建用户」口径同步 =="
    [ -f "$UIDOC" ] || fail "缺少 $UIDOC"
    SECTION="$ROOT/tmp/verify-2679-r7-section.md"
    awk '/^#### 人员管理·创建用户（#2068）/{flag=1} flag && /^#### / && !/人员管理·创建用户/{if(seen){exit}} flag{print; seen=1}' "$UIDOC" > "$SECTION"
    [ -s "$SECTION" ] || fail "未找到「人员管理·创建用户（#2068）」小节"
    wc -l "$SECTION"

    need R7_UIDOC_ENTRY "创建维修师" "$SECTION"
    need R7_UIDOC_GATE "instrument:update" "$SECTION"
    need R7_UIDOC_SINGLE_MODAL "CreateTechnicianModal" "$SECTION"
    need R7_UIDOC_SINGLE_ENDPOINT "POST /users" "$SECTION"
    need R7_UIDOC_CONFLICT_ALERT "FormConflictAlert" "$SECTION"
    need R7_UIDOC_40310_NOTE "40310" "$SECTION"
    # #2679（Round 2）：两处入口门控不同，文档必须分条写清（/staff 表达式 vs /staff/direct 仅 merchant_admin），
    # 不得再把两处写成一个合并表达式（旧写法已从文档删除，出现即 FAIL）。
    need R7_UIDOC_DIRECT_GATE '门控仍为仅 `merchant_admin`' "$SECTION"
    need R7_UIDOC_DIRECT_NO_PERM '该页**不校验** `instrument:update`' "$SECTION"
    forbid R7_UIDOC_NO_MERGED_GATE '保留同一入口。门控' "$SECTION"
    # #2679（Round 2）：#2070 遗留的「维修师傅类型」措辞与「表单首项不再是用户类型 Radio」矛盾，已改写
    forbid R7_UIDOC_NO_STALE_TYPE '维修师傅类型' "$SECTION"
    forbid R7_UIDOC_NO_STALE_RADIO "网点员工 / 维修师傅 / 商户直属员工" "$SECTION"
    forbid R7_UIDOC_NO_STALE_RADIO_HEAD "表单首项 = 用户类型" "$SECTION"
    echo "R7_OK"
    ;;
esac
