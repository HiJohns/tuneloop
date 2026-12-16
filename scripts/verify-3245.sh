#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3245.sh — evidence runner for #3245
#   测试协议缺口：`TestMain` 强制 simple protocol，掩盖 pgx 参数类型推断错误
#   （#3244 在预生产/生产 500，而测试全绿）。
#
# 用法：bash scripts/verify-3245.sh <r1..r4|selfcheck>
#   r1  docs/evidence/3245/R1-protocol-proof.txt     扩展档红/绿 + simple 档对照（同一 SQL）
#   r2  docs/evidence/3245/R2-existing-suites.txt    #3047 simple 档抽样 + #3244 扩展档邻接用例
#   r3  docs/evidence/3245/R3-helper-contract.txt    helper 契约（失败即 fatal、单点共享）
#   r4  docs/evidence/3245/R4-doc.txt                文档口径（合法取值 + `extended` 非法反例）
#
# 约定（#3046 / #3245 D5）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3245（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 回显全量套件被禁止（P20）：r1/r2 只跑 `-run` 定向用例。
#   * 合同对账是全套（r1..r4 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c872ee8535375dc58b72747e2046ae6ba506f133"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3245
OUT_DIR="$REPO/docs/evidence/$ISSUE"
HELPER_FILE="backend/testutil/extended_protocol.go"
DOC_FILE="docs/ops/test-protocol.md"
TEST_3244_FILE="backend/handlers/public_instruments_discount_sql_3244_test.go"
TEST_3245_FILE="backend/handlers/extended_protocol_3245_test.go"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3245}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3245}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-$ISSUE}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# run_case <mode> <go test -run regexp> <exit-token> —— 定向后端用例（-v 以取 token）
run_case() {
  local mode=$1 run_expr=$2 exit_token=$3
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "$run_expr" ) > "$raw" 2>&1
  local test_rc=$?
  # #3245 用例 token 前缀 EXT3245_TOKEN（SIMPLE_UNTYPED_OK 属 simple 对照档，
  # 按合同命名为 SIMPLE3245_UNTYPED_OK）；#3244 邻接用例为 DISC3244_TOKEN。
  sed -n 's/.*EXT3245_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p' "$raw" | sort -u \
    | awk -F= '{ if ($1 == "SIMPLE_UNTYPED_OK") print "SIMPLE3245_" substr($0, length("SIMPLE_") + 1); else print "EXT3245_" $0 }' >> "$LOG"
  sed -n 's/.*DISC3244_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p' "$raw" | sort -u >> "$LOG"
  note "${exit_token}=${test_rc}"
  [ "$test_rc" = "0" ] || { fail "定向用例 ${run_expr} 未通过（见 ${exit_token}）"; tail -40 "$raw" >> "$LOG"; }
  expect_token "${exit_token}" 0
}

finish() { # artifact-name
  local art="$OUT_DIR/$1" lib_rc=0 provline
  # provenance 先算到变量再截断 tracked 产物（否则 dirty 恒为 true）。
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$art"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" | tee -a "$art"
    lib_rc=${PIPESTATUS[0]}
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail | tee -a "$art"
    lib_rc=1
  fi
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

# strip_go_comments — 去掉行注释后再做静态计数（注释里的 `t.Skip` 不算调用）。
strip_go_comments() { sed -E 's://.*$::' "$1"; }

case "$MODE" in

r1)
  # 同一 SQL 的三种落点：扩展档未类型化（红）/ 扩展档带 cast（绿）/ simple 档未类型化（对照）。
  run_case r1 '^TestExtendedProtocol3245$' EXT3245_TEST_EXIT
  expect_token EXT3245_UNTYPED_FAILS 1
  expect_token EXT3245_CAST_OK 1
  expect_token SIMPLE3245_UNTYPED_OK 1
  expect_token EXT3245_PG_MODE cache_statement
  finish "R1-protocol-proof.txt"
  ;;

r2)
  # simple 档既有排序契约不回退；#3244 的扩展档用例在 helper 收敛后仍全绿。
  run_case r2simple '^TestPublicInstrumentsPriceSort3047$' SIMPLE3047_TEST_EXIT
  run_case r2ext '^(TestDiscountCaseSQLText3244|TestDiscountCaseSQLRuntime3244|TestPublicInstrumentsPriceSort3244)$' EXT3244_TEST_EXIT
  if [ "$(grep -E '^TEST_PG_MODE=' "$LOG" | tail -1 | cut -d= -f2-)" = "cache_statement" ]; then
    note "EXT3244_PG_MODE_CACHE_STATEMENT=1"
  else
    note "EXT3244_PG_MODE_CACHE_STATEMENT=0"
  fi
  expect_token EXT3244_PG_MODE_CACHE_STATEMENT 1
  finish "R2-existing-suites.txt"
  ;;

r3)
  # helper 契约：失败即 fatal（不得 skip）、两个测试文件都引用共享实现。
  for f in "$HELPER_FILE" "$TEST_3244_FILE" "$TEST_3245_FILE"; do
    [ -r "$f" ] || fail "缺少文件：$f"
  done

  helper_skip_count=0
  if [ -r "$HELPER_FILE" ]; then
    helper_skip_count="$(strip_go_comments "$HELPER_FILE" | grep -cE '\bt\.Skip(f)?\(' | tr -d ' ')"
  fi
  note "HELPER_SKIP_COUNT=${helper_skip_count}"

  helper_fatal=0
  if [ -r "$HELPER_FILE" ] \
     && grep -qE '\bt\.Fatalf\(' "$HELPER_FILE" \
     && [ "$helper_skip_count" = "0" ]; then
    helper_fatal=1
  fi
  note "HELPER_FATAL_ON_CONNECT_FAIL=${helper_fatal}"

  shared=1
  for f in "$TEST_3244_FILE" "$TEST_3245_FILE"; do
    grep -q 'testutil\.OpenExtendedDB(' "$f" 2>/dev/null || shared=0
  done
  # 只有一处 DSN 拼装点（helper）；测试文件不得各自拼 default_query_exec_mode
  # （注释里的说明不算——按 strip_go_comments 口径只看代码）。
  local_dup=0
  for f in "$TEST_3244_FILE" "$TEST_3245_FILE"; do
    [ -r "$f" ] || continue
    n="$(strip_go_comments "$f" | grep -cE 'default_query_exec_mode=' | tr -d ' ')"
    local_dup=$((local_dup + n))
  done
  [ "$local_dup" = "0" ] || shared=0
  note "HELPER_DSN_DUP_SITES=${local_dup}"
  note "HELPER_SHARED_BY_3244=${shared}"

  expect_token HELPER_SKIP_COUNT 0
  expect_token HELPER_FATAL_ON_CONNECT_FAIL 1
  expect_token HELPER_SHARED_BY_3244 1
  finish "R3-helper-contract.txt"
  ;;

r4)
  # 文档口径：合法取值必须出现；`extended` 必须被明确标注为非法字面值（反例）。
  [ -r "$DOC_FILE" ] || fail "缺少文档：$DOC_FILE"
  mode_lines=0
  illegal_lines=0
  if [ -r "$DOC_FILE" ]; then
    mode_lines="$(grep -cE 'default_query_exec_mode=cache_statement' "$DOC_FILE" | tr -d ' ')"
    illegal_lines="$(grep -E 'default_query_exec_mode=extended' "$DOC_FILE" | grep -cE '不是合法|非法|invalid' | tr -d ' ')"
    note "=== 合法取值行 ==="
    grep -nE 'default_query_exec_mode=cache_statement' "$DOC_FILE" >> "$LOG" || true
    note "=== 反例行 ==="
    grep -nE 'default_query_exec_mode=extended' "$DOC_FILE" >> "$LOG" || true
  fi
  if [ "${mode_lines:-0}" -ge 1 ]; then note "DOC_EXTENDED_MODE_MENTION=1"; else note "DOC_EXTENDED_MODE_MENTION=0"; fi
  if [ "${illegal_lines:-0}" -ge 1 ]; then note "DOC_ILLEGAL_LITERAL_NOTE=1"; else note "DOC_ILLEGAL_LITERAL_NOTE=0"; fi
  expect_token DOC_EXTENDED_MODE_MENTION 1
  expect_token DOC_ILLEGAL_LITERAL_NOTE 1
  finish "R4-doc.txt"
  ;;
esac
