#!/usr/bin/env bash
# #2918: 零用例守卫 —— go test 选择器零匹配 / 全 skip / 无 test 文件时显式判红。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-3028.sh — 证据生成器（#3028 bindmsg 称呼缺口收尾）
#
# 口径（Accepted Plan Rev 2）：
#   - 称呼的唯一 owner 是 backend/bindmsg 的 bindFieldLabels（全局表）；
#     本单 11 个字段语义唯一，只进全局表，bindFieldLabelsScoped 不动（D2）。
#   - 生产入口的 12 个 required 站点已按 #2881 走 bindmsg.Message*(err) + 40002，
#     本单不改调用方，只补表；R2 的证据是「handler 生产入口」而非新增调用点。
#   - base 树取 `git merge-base origin/develop HEAD`，拷贝两个新测试文件后用同一
#     组 -run 选择器运行（不放宽断言）→ 必须红；修后 HEAD → 必须绿（R3）。
#
# 用法：bash scripts/verify-3028.sh <r1|r2|r3>
#   r1 docs/evidence/3028/R1-label-table.txt   11 行称呼表 + 两个渲染面 + 全表无 ASCII
#   r2 docs/evidence/3028/R2-handler-msgs.txt  23 例生产入口（12 required + 11 类型错误）
#   r3 docs/evidence/3028/R3-red-green.txt     base 树红 / 修后树绿
#
# 每个 artifact 首行 provenance（P14）：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，
# 其后 `GENERATED_AT_HEAD=<sha>`。锚点 = 本 Issue 的 fix commit（FIX_REF 可覆盖）。
# 重命令一律经 heavy-run.sh 取锁；handler 测试用一次性 PG（127.0.0.1:15433，
# 库名由 TUNELOOP_TEST_DB 决定），不碰 dev 库。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="46153e27f506ffc13dd28ffbc7868bb035cd53b5"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    echo "usage: $0 <r1|r2|r3>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3028
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
BINDMSG_TEST="backend/bindmsg/bindmsg_3028_test.go"
HANDLER_TEST="backend/handlers/bind_labels_3028_test.go"
BINDMSG_SELECTOR='^TestFieldLabel3028$'
HANDLER_SELECTOR='^TestBindLabels3028$'

# One-time PostgreSQL (#2341 口径): never jobmaster-postgres.
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
export TMPDIR GOCACHE

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    if [ -n "${HEAVY_LOCK_DIR:-}" ]; then
      bash "$HEAVY_RUN" --dir "$HEAVY_LOCK_DIR" -- "$@"
    else
      bash "$HEAVY_RUN" -- "$@"
    fi
  else
    "$@"
  fi
}

require_tokens() { # log tokens...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-label-table.txt"
    ( cd "$REPO/backend" && heavy go test ./bindmsg -run "$BINDMSG_SELECTOR" \
        -count=1 -v -timeout 10m ) > "$WORK/r1.test.log" 2>&1
    TEST_RC=$?
    gtg_verify_log "$WORK/r1.test.log" "r1" > "$WORK/r1.guard.log" 2>&1 || TEST_RC=1
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 11 个 required 面字段的称呼（Accepted Plan §2.1）：JSON 名与 Go 字段名双写法同值、"
      echo "# required 面/类型错误面逐字命中、全表无 ASCII、未登记字段仍兜底 JSON 名"
      grep -oE 'ROW_3028 [a-z_]+=[^[:space:]]+|LABELS_3028=[0-9]+|LABEL_ASCII_LEAK=[0-9]+|LABELS_TOTAL=[0-9]+|REQUIRED_MSGS=[0-9]+|TYPE_MSGS=[0-9]+|UNKNOWN_FALLBACK=[0-9]+' \
        "$WORK/r1.test.log"
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r1.guard.log" | sed 's/^/# /'
      printf 'TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -40 "$WORK/r1.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'TEST_EXIT=0' 'LABELS_3028=11' 'LABEL_ASCII_LEAK=0' \
      'REQUIRED_MSGS=11' 'TYPE_MSGS=11' 'UNKNOWN_FALLBACK=1' \
      'ROW_3028 category_id=分类' 'ROW_3028 technician_id=维修师傅' \
      'ROW_3028 encrypted_data=手机号密文' 'ROW_3028 iv=加密向量' \
      'ROW_3028 leg=物流段数' 'ROW_3028 new_quote_cents=新报价金额' \
      'ROW_3028 incurred_cents=已发生金额' 'ROW_3028 rating=评分' \
      'ROW_3028 days=租赁天数' 'ROW_3028 refresh_token=刷新令牌' \
      'ROW_3028 merge_ticket=合并凭证' || RC=1
    ;;

  r2)
    NAME="R2-handler-msgs.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run "$HANDLER_SELECTOR" \
        -count=1 -v -timeout 20m ) > "$WORK/r2.test.log" 2>&1
    TEST_RC=$?
    gtg_verify_log "$WORK/r2.test.log" "r2" > "$WORK/r2.guard.log" 2>&1 || TEST_RC=1
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 23 例生产入口（12 required 站点 + 11 类型错误面）：HTTP 400 + code 40002 +"
      echo "# §2.1 称呼逐字命中，且响应不含 ASCII 字段名与旧 <json 名>不能为空 形态"
      grep -oE 'HANDLER_[A-Z0-9_]+=[0-9]+' "$WORK/r2.test.log"
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r2.guard.log" | sed 's/^/# /'
      printf 'TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -60 "$WORK/r2.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'TEST_EXIT=0' 'HANDLER_CASES=23' 'HANDLER_400=23' \
      'HANDLER_40002=23' 'HANDLER_EXACT=23' 'HANDLER_ASCII_LEAK=0' \
      'HANDLER_ASCII_NEGATIVE=0' || RC=1
    ;;

  r3)
    NAME="R3-red-green.txt"
    RED_TREE="$REPO/tmp/wt-$ISSUE-red"
    RED_BASE="${BASE_REF:-$(git merge-base origin/develop HEAD)}"

    git worktree remove --force "$RED_TREE" >/dev/null 2>&1 || true
    rm -rf "$RED_TREE"
    git worktree add --detach "$RED_TREE" "$RED_BASE" >/dev/null 2>&1 || {
      echo "INFRA:RED_WORKTREE_FAILED (base=$RED_BASE)" >&2
      exit 2
    }
    # The two new test files are copied into the red tree so the red run keeps the
    # SAME assertions; only the fix (the 11 label table rows) is absent.
    cp "$REPO/$BINDMSG_TEST" "$RED_TREE/$BINDMSG_TEST"
    cp "$REPO/$HANDLER_TEST" "$RED_TREE/$HANDLER_TEST"
    RED_TREE_HEAD="$(git -C "$RED_TREE" rev-parse HEAD)"

    ( cd "$RED_TREE/backend" && heavy go test ./bindmsg -run "$BINDMSG_SELECTOR" \
        -count=1 -v -timeout 10m ) > "$WORK/red-bindmsg.log" 2>&1
    RED_BINDMSG_EXIT=$?
    ( cd "$RED_TREE/backend" && heavy go test ./handlers -run "$HANDLER_SELECTOR" \
        -count=1 -v -timeout 20m ) > "$WORK/red-handler.log" 2>&1
    RED_HANDLER_EXIT=$?

    ( cd "$REPO/backend" && heavy go test ./bindmsg -run "$BINDMSG_SELECTOR" \
        -count=1 -v -timeout 10m ) > "$WORK/green-bindmsg.log" 2>&1
    GREEN_BINDMSG_EXIT=$?
    gtg_verify_log "$WORK/green-bindmsg.log" "r3-green-bindmsg" > "$WORK/green-bindmsg.guard.log" 2>&1 || GREEN_BINDMSG_EXIT=1
    ( cd "$REPO/backend" && heavy go test ./handlers -run "$HANDLER_SELECTOR" \
        -count=1 -v -timeout 20m ) > "$WORK/green-handler.log" 2>&1
    GREEN_HANDLER_EXIT=$?
    gtg_verify_log "$WORK/green-handler.log" "r3-green-handler" > "$WORK/green-handler.guard.log" 2>&1 || GREEN_HANDLER_EXIT=1

    git worktree remove --force "$RED_TREE" >/dev/null 2>&1 || true
    git worktree prune >/dev/null 2>&1 || true

    RED_BINDMSG_FAIL=0; [ "$RED_BINDMSG_EXIT" != "0" ] && RED_BINDMSG_FAIL=1
    RED_HANDLER_FAIL=0; [ "$RED_HANDLER_EXIT" != "0" ] && RED_HANDLER_FAIL=1
    # The defect must be visible in the red log, not merely "the test was red":
    # the pre-fix message really was `参数不合法：category_id不能为空`.
    RED_ASCII_SHOWN=0
    grep -Fq '参数不合法：category_id不能为空' "$WORK/red-handler.log" && RED_ASCII_SHOWN=1
    R3_OK=0
    if [ "$RED_BINDMSG_FAIL" = "1" ] && [ "$RED_HANDLER_FAIL" = "1" ] && \
       [ "$RED_ASCII_SHOWN" = "1" ] && \
       [ "$GREEN_BINDMSG_EXIT" = "0" ] && [ "$GREEN_HANDLER_EXIT" = "0" ]; then
      R3_OK=1
    fi

    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# base 树 = merge-base(origin/develop, HEAD) 的 worktree + 两个新测试文件副本；"
      echo "# 同一组 -run 选择器：base 必红（缺陷真的复现），修后 HEAD 必绿"
      printf 'RED_TREE_HEAD=%s\n' "$RED_TREE_HEAD"
      printf 'RED_BINDMSG_EXIT=%s\n' "$RED_BINDMSG_EXIT"
      printf 'RED_BINDMSG_FAIL=%s\n' "$RED_BINDMSG_FAIL"
      printf 'RED_HANDLER_EXIT=%s\n' "$RED_HANDLER_EXIT"
      printf 'RED_HANDLER_FAIL=%s\n' "$RED_HANDLER_FAIL"
      printf 'RED_ASCII_SHOWN=%s\n' "$RED_ASCII_SHOWN"
      printf 'GREEN_BINDMSG_EXIT=%s\n' "$GREEN_BINDMSG_EXIT"
      printf 'GREEN_HANDLER_EXIT=%s\n' "$GREEN_HANDLER_EXIT"
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/green-bindmsg.guard.log" | sed 's/^/# green-bindmsg /'
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/green-handler.guard.log" | sed 's/^/# green-handler /'
      printf 'R3_OK=%s\n' "$R3_OK"
      if [ "$R3_OK" != "1" ]; then
        echo "--- red bindmsg output (tail) ---"
        tail -30 "$WORK/red-bindmsg.log"
        echo "--- red handler output (tail) ---"
        tail -30 "$WORK/red-handler.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'RED_TREE_HEAD=' 'RED_BINDMSG_FAIL=1' 'RED_HANDLER_FAIL=1' \
      'RED_ASCII_SHOWN=1' 'GREEN_BINDMSG_EXIT=0' 'GREEN_HANDLER_EXIT=0' 'R3_OK=1' || RC=1
    ;;
esac

ARTIFACT="$OUT_DIR/$NAME"
emit_footer() { # file
  if [ "$RC" = "0" ]; then
    printf 'RESULT: PASS\n' >> "$1"
  else
    printf 'RESULT: FAIL (mode=%s)\n' "$MODE" >> "$1"
  fi
}
emit_footer "$LOG"

# artifacts are committed evidence: keep them byte-stable and free of tmp paths
sed "s#$WORK#<work>#g" "$LOG" > "$ARTIFACT.raw"
mv "$ARTIFACT.raw" "$ARTIFACT"
echo "ARTIFACT:$ARTIFACT"
sed -n '2,$p' "$ARTIFACT" | sed 's/^/  /'
if [ "$RC" = "0" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL (mode=$MODE)"
exit 1
