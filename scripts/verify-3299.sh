#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3299.sh — 证据执行器（#3299 组织昵称数据模型 + 展示名解析单一 owner）
#
# 用法：bash scripts/verify-3299.sh <r1|r2|r3|r4|selfcheck>   # 产物写到 stdout
#   bash scripts/verify-3299.sh r1 > docs/evidence/3299/R1-resolver.txt 2>&1
#
#   r1  R1-resolver.txt         解析矩阵 12 例 + 受众 fail-safe（纯函数 + go build）
#   r2  R2-tenant-nicknames.txt 组织昵称批量装载（真实 PG：租户隔离 / 空串 / 去重 / 空入参）
#   r3  R3-migration.txt        迁移重放（up/down/幂等/唯一约束）+ 三处登记
#   r4  R4-docs.txt             文档口径静态锚点（api.md §1.8 / ui.md §1.7 小节内）
#   selfcheck                   只验接线（provenance + 合同对账），不跑重命令
#
# #3046：验收 token 的唯一来源是 plan 的 `## Evidence Contract`；本脚本
# `. scripts/verify-lib.sh`，产物首行 `verify_lib_provenance`、末行
# `verify_lib_finish`（自动对账整张合同）。
#
# 产物只由 stdout 写一次：调用方负责重定向（脚本内部不再二次打开同一路径）。
# 对账需两遍：首遍兄弟产物未齐时会先红，四模式各跑两遍后全部 `RESULT: PASS`。
#
# provenance 的 `dirty` 取自 generation 时刻的 tracked 改动：直接重定向到
# `docs/evidence/...`（tracked）会让该文件在被截断的瞬间就构成 dirty=true。
# 因此正式证据按「先写 tmp 暂存目录（`VERIFY_DIR_3299=<base>`，`<base>/docs/evidence/3299/...`），
# 全部 PASS 后再拷回 `docs/evidence/3299/` 并单独提交」的方式生成，得到 `dirty=false`。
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

ISSUE=3299
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    echo "usage: bash scripts/verify-3299.sh r1|r2|r3|r4|selfcheck" >&2
    exit 2
    ;;
esac

# 本机 /tmp 是受限 tmpfs（usrquota）：Go 临时目录一律放 home 侧缓存。
GO_TMP="${TMPDIR_3299:-$HOME/.cache/tuneloop-build-$ISSUE}"
mkdir -p "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"
export PATH="${PATH_3299:-/usr/local/go/bin:$PATH}"

# 真实 PG 夹具（与 #2643 / #2949 同口径）；缺库必须红，不得 SKIP。
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3299}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
unset TUNELOOP_TEST_ALLOW_SKIP

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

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

# tok <log> <NAME> → 日志里最后一条 NAME=<整数> 的值；缺失输出 "-"。
tok() {
  local v
  v="$(grep -oE "$2=[0-9]+" "$1" 2>/dev/null | tail -1 | cut -d= -f2)"
  printf '%s\n' "${v:--}"
}

# to01 <int> → 计数归一为 0/1（文档锚点用；负例是「删掉则变 0」）。
to01() {
  if [ "${1:-0}" = "0" ] || [ -z "${1:-}" ]; then printf '0\n'; else printf '1\n'; fi
}

# count_passed <log> → 顶层 `--- PASS:` 行数（子测试有缩进，不计）。
count_passed() {
  grep -cE '^--- PASS: ' "$1" 2>/dev/null || true
}

# row_val <log> <n> → 解析矩阵第 n 行的实际值（`T3299_ROW_<n>=`，可为空串）。
row_val() {
  sed -n "s/.*T3299_ROW_$2=//p" "$1" 2>/dev/null | tail -1
}

row_ok() { # <log> <n> <expected>
  if [ "$(row_val "$1" "$2")" = "$3" ]; then printf '1\n'; else printf '0\n'; fi
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4)"
  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3299:+--dir "$VERIFY_DIR_3299"}
  exit $?
fi

# ---------------------------------------------------------------------------
# R1：解析矩阵（12 用例）+ 受众 fail-safe + go build
# ---------------------------------------------------------------------------
row_r1() {
  local log="$ROOT/tmp/verify-$ISSUE-r1.log"
  mkdir -p "$ROOT/tmp" || return 2

  local build_rc=1
  run_heavy "$ROOT/backend" go build ./... > "$ROOT/tmp/verify-$ISSUE-build.log" 2>&1
  build_rc=$?

  run_heavy "$ROOT/backend" go test ./services \
    -run '^(TestResolveDisplayNameMatrix3299|TestResolveDisplayNameAudienceFailSafe3299)$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?

  local build_ok=0
  [ "$build_rc" = "0" ] && build_ok=1

  local rows total
  rows="$(grep -oE 'T3299_ROW_[0-9]+=' "$log" 2>/dev/null | sort -u | wc -l | tr -d ' ')"
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 解析矩阵 12 例 + 未知受众 fail-safe（go build + go test ./services -run '^(TestResolveDisplayNameMatrix3299|TestResolveDisplayNameAudienceFailSafe3299)\$'，rc test=$test_rc）"
  echo "# 行值来自测试日志 T3299_ROW_<n>=<got>（工作场合永不回退个人昵称 / 顾客场合不读组织昵称）"
  emit "R1_BUILD_OK=$build_ok"
  emit "R1_STAFF_ORG_FIRST=$(row_ok "$log" 1 '组织昵称B')"
  emit "R1_STAFF_FALLBACK_NAME=$(row_ok "$log" 2 '个人姓名')"
  emit "R1_STAFF_IGNORES_PERSONAL_NICKNAME=$(row_ok "$log" 5 '个人姓名')"
  emit "R1_CUSTOMER_NICKNAME_FIRST=$(row_ok "$log" 6 '个人昵称')"
  emit "R1_CUSTOMER_FALLBACK_NAME=$(row_ok "$log" 7 '个人姓名')"
  local username_last=0
  if [ "$(row_val "$log" 3)" = "u1" ] && [ "$(row_val "$log" 8)" = "u1" ]; then username_last=1; fi
  emit "R1_USERNAME_LAST_RESORT=$username_last"
  emit "R1_UNKNOWN_AUDIENCE_NO_ORG=$(row_ok "$log" 9 '个人昵称')"
  local whitespace=0
  if [ "$(row_val "$log" 10)" = "个人姓名" ] && [ "$(row_val "$log" 11)" = "个人姓名" ]; then whitespace=1; fi
  emit "R1_WHITESPACE_UNSET=$whitespace"
  local empty_input=0
  if grep -qE 'T3299_ROW_4=$' "$log" 2>/dev/null; then empty_input=1; fi
  emit "R1_EMPTY_INPUT_EMPTY=$empty_input"
  emit "R1_MULTITENANT_NO_CROSSTALK=$(row_ok "$log" 12 'B|C')"
  emit "R1_TABLE_CASES=${rows:-0}"
  emit "R1_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r1-services"; then
    echo "# go-test-guard: r1 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r1.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3299:+--dir "$VERIFY_DIR_3299"}
}

# ---------------------------------------------------------------------------
# R2：组织昵称批量装载（真实 PG）
# ---------------------------------------------------------------------------
row_r2() {
  local log="$ROOT/tmp/verify-$ISSUE-r2.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./services -run '^TestLoadTenantNicknames3299$' -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 组织昵称批量装载（真实 PG：tenant T1 两个已命名用户 + 一个空串 + T2 跨租户行；rc test=$test_rc）"
  echo "# 断言：租户隔离（T2 不返回）、空串不入 map、重复 userID 幂等、空入参不查库"
  emit "R2_LOADED_COUNT=$(tok "$log" R2_LOADED_COUNT)"
  emit "R2_TENANT_ISOLATED=$(tok "$log" R2_TENANT_ISOLATED)"
  emit "R2_EMPTY_NICKNAME_OMITTED=$(tok "$log" R2_EMPTY_NICKNAME_OMITTED)"
  emit "R2_DEDUPE_IDS=$(tok "$log" R2_DEDUPE_IDS)"
  emit "R2_EMPTY_TENANT_NO_MAP=$(tok "$log" R2_EMPTY_TENANT_NO_MAP)"
  emit "R2_EMPTY_USERS_NO_MAP=$(tok "$log" R2_EMPTY_USERS_NO_MAP)"
  emit "R2_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r2-services"; then
    echo "# go-test-guard: r2 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r2.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3299:+--dir "$VERIFY_DIR_3299"}
}

# ---------------------------------------------------------------------------
# R3：迁移重放 + 三处登记 + 整目录版本唯一 + 跨分支版本领先性
# ---------------------------------------------------------------------------
row_r3() {
  local log="$ROOT/tmp/verify-$ISSUE-r3.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./database \
    -run '^(TestTenantUserProfilesMigration3299|TestTenantUserProfilesRegistration3299|TestMigrationVersionsUnique3299)$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  # Rev 3：本单迁移必须严格大于 origin/develop 现最大版本，否则已跑过高版本的库
  # 会在 m.Up() 时跳过本迁移 → 表缺失 → 启动 FATAL（#1986/#1913 同类停机面）。
  # origin/develop 缺失时不静默：打印原因并让 token 取 `-`（该行 FAIL）。
  local ours=20261212001 dev_max above
  if git rev-parse --verify -q origin/develop >/dev/null 2>&1; then
    dev_max="$(git ls-tree --name-only origin/develop backend/database/migrations/ \
      | sed 's#.*/##' | grep -oE '^[0-9]+' | sort -n | tail -1)"
  else
    dev_max=""
  fi
  if [ -z "${dev_max:-}" ]; then
    above="-"
    echo "# origin/develop 缺失，请先 git fetch（无法判定版本领先性）"
  elif [ "$ours" -gt "$dev_max" ]; then
    above=1
  else
    above=0
  fi

  printf '%s\n' "$PROV"
  echo "# 迁移重放（一次性 scratch schema：up→列/唯一索引/唯一约束→二次 up→down→再 up）+ 三处登记 + 整目录 (version, direction) 唯一；rc test=$test_rc"
  echo "# ours=$ours dev_max=${dev_max:-missing}"
  emit "R3_UP_COLUMNS=$(tok "$log" R3_UP_COLUMNS)"
  emit "R3_UNIQUE_INDEX=$(tok "$log" R3_UNIQUE_INDEX)"
  emit "R3_UNIQUE_ENFORCED=$(tok "$log" R3_UNIQUE_ENFORCED)"
  emit "R3_UP_TWICE_IDEMPOTENT=$(tok "$log" R3_UP_TWICE_IDEMPOTENT)"
  emit "R3_DOWN_DROPS=$(tok "$log" R3_DOWN_DROPS)"
  emit "R3_UP_AFTER_DOWN=$(tok "$log" R3_UP_AFTER_DOWN)"
  emit "R3_ARTIFACT_REGISTERED=$(tok "$log" R3_ARTIFACT_REGISTERED)"
  emit "R3_MODELS_VALIDATE_REGISTERED=$(tok "$log" R3_MODELS_VALIDATE_REGISTERED)"
  emit "R3_TEST_TABLES_REGISTERED=$(tok "$log" R3_TEST_TABLES_REGISTERED)"
  emit "R3_VERSIONS_UNIQUE=$(tok "$log" R3_VERSIONS_UNIQUE)"
  emit "R3_VERSION_ABOVE_DEVELOP=$above"
  emit "R3_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r3-database"; then
    echo "# go-test-guard: r3 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r3.log）"
  fi

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3299:+--dir "$VERIFY_DIR_3299"}
}

# ---------------------------------------------------------------------------
# R4：文档口径（只在新增小节内命中）
# ---------------------------------------------------------------------------
section_of() { # <file> <heading-regex>
  awk -v pat="$2" '$0 ~ pat {f=1; print; next} f && /^## / {exit} f {print}' "$1"
}

row_r4() {
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md"
  [ -f "$api" ] || { echo "ERROR: missing $api" >&2; return 2; }
  [ -f "$ui" ] || { echo "ERROR: missing $ui" >&2; return 2; }

  local api_sec ui_sec
  api_sec="$(section_of "$api" '^### 1.8 展示名解析')"
  ui_sec="$(section_of "$ui" '^### 1.7 展示名口径')"

  local api_section api_staff api_customer api_realname ui_table ui_noconcat
  api_section="$(printf '%s\n' "$api_sec" | grep -cE '^### 1.8 展示名解析')"
  api_staff="$(printf '%s\n' "$api_sec" | grep -cE 'AudienceStaff.*组织昵称 → 个人姓名')"
  api_customer="$(printf '%s\n' "$api_sec" | grep -cE 'AudienceCustomer.*不得.*读取组织昵称')"
  api_realname="$(printf '%s\n' "$api_sec" | grep -cF '展示用 `users.name`；实名审核用 `users.real_name`')"
  local ui_work ui_customer
  ui_work="$(printf '%s\n' "$ui_sec" | grep -cE '^\| 工作场景.*组织昵称.*个人姓名')"
  ui_customer="$(printf '%s\n' "$ui_sec" | grep -cE '^\| 顾客场景.*个人昵称.*个人姓名')"
  if [ "${ui_work:-0}" != "0" ] && [ "${ui_customer:-0}" != "0" ]; then ui_table=1; else ui_table=0; fi
  ui_noconcat="$(printf '%s\n' "$ui_sec" | grep -cF '前端不得自拼 `nickname || name`')"

  printf '%s\n' "$PROV"
  echo "# 文档口径静态锚点（api.md §1.8 / ui.md §1.7 小节内计数，归一为 0/1）"
  emit "R4_API_SECTION=$(to01 "$api_section")"
  emit "R4_API_STAFF_RULE=$(to01 "$api_staff")"
  emit "R4_API_CUSTOMER_RULE=$(to01 "$api_customer")"
  emit "R4_API_REALNAME_AUTHORITY=$(to01 "$api_realname")"
  emit "R4_UI_AUDIENCE_TABLE=$ui_table"
  emit "R4_UI_NO_LOCAL_CONCAT=$(to01 "$ui_noconcat")"

  verify_lib_finish "$ISSUE" ${VERIFY_DIR_3299:+--dir "$VERIFY_DIR_3299"}
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac
