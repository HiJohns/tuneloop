#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3042.sh — 证据生成器（#3042 bindmsg 类型错误面夹具改为生产形状）
#
# 口径（Accepted Plan Rev 2）：
#   - 平台钉定：r1–r4 全部显式 `GOTOOLCHAIN=go1.25.0`（= 波次工具链，与
#     backend/go.mod 的 `go 1.25.0` 一致）。`go version` 复核失败 →
#     `INFRA:TOOLCHAIN_UNAVAILABLE` + exit 2（fail-closed，禁止回退宿主默认）。
#   - B1/B2：夹具走 `reflect.StructOf` 单字段探针（生产 gin 绑定形状），并回传
#     `UnmarshalTypeError.Field` 供 `FIELD_MATCH` 自证。
#   - B3：空 `Field` 的类型错误显式构造，断言仍走 `FallbackMessage`（与 toolchain 无关）。
#   - 本单不改 backend/bindmsg/bindmsg.go 与任何 handler（D2/D3）。
#
# 用法：bash scripts/verify-3042.sh <r1|r2|r3|r4|selfcheck>
#   r1 docs/evidence/3042/R1-type-face.txt        修后 HEAD：72 行类型面 + 夹具自证 + 兜底负例
#   r2 docs/evidence/3042/R2-red-green.txt        波次 commit 上同码换夹具：旧红 / 新绿
#   r3 docs/evidence/3042/R3-package-regression.txt  bindmsg 包级回归（19 用例）
#   r4 docs/evidence/3042/R4-legacy-contract.txt  #3030 R1 契约在修后重新可复现（台账不动）
#
# 每个 artifact 首行 provenance（P14）：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，
# 第二行 `GENERATED_AT_HEAD=<sha>`，第三行 `# toolchain=go1.25.0`（注释，不新增 token）。
# #3046/#3125：source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账；
# selfcheck 只做接线自检（不触发工具链/重命令，不写产物）。
# #3125 R2（fixreview）：断言失败时不得让 verify_lib_finish 追加 `RESULT: PASS`
# （lib_finish_artifact 只在 rc=0 时对账，失败分支写 `RESULT: FAIL`，末行与退出码一致）。
# 重命令（go test）一律经 heavy-run.sh 持 host 锁（#2651）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2ca8b4c8bf30a9af6ef544162f830af05cef7b35"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# #2918：零用例守卫（选择器零匹配 / 全 skip 不得判绿）
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|selfcheck>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3042

# #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
if [ "${MODE:-}" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
BINDMSG_TEST="backend/bindmsg/bindmsg_3030_test.go"
BINDMSG_SELECTOR='^TestFieldLabel3030$'
WAVE_SHA="${WAVE_SHA:-c1082193f96b0de6c9198a50fcbb016bdfd6b7c3}"
TOOLCHAIN="${TOOLCHAIN:-go1.25.0}"

# --- toolchain pin (fail-closed) -------------------------------------------
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
if ! command -v go >/dev/null 2>&1; then
  echo "INFRA:TOOLCHAIN_UNAVAILABLE (go not found)" >&2
  exit 2
fi
export GOTOOLCHAIN="$TOOLCHAIN"
GO_VERSION="$(go env GOVERSION 2>/dev/null || true)"
if [ "$GO_VERSION" != "$TOOLCHAIN" ]; then
  echo "INFRA:TOOLCHAIN_UNAVAILABLE (want $TOOLCHAIN, got ${GO_VERSION:-none})" >&2
  exit 2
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
dirty_flag() {
  # 证据产物自身（docs/evidence/<issue>/）不计入 dirty：它们由本脚本生成/覆盖。
  if [ -z "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" 2>/dev/null)" ]; then
    echo false
  else
    echo true
  fi
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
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

# lib_finish_artifact <rc> — 产物落盘后写末行 RESULT（#3046 契约）。
# #3125 R2（fixreview）：只有当断言本身全部通过时才做合同对账；断言已失败时无条件调用
# verify_lib_finish 会在合同 token 齐全的情况下追加 `RESULT: PASS`，与进程 exit 1 矛盾。
lib_finish_artifact() {
  local rc="$1"
  if [ "$rc" = "0" ]; then
    verify_lib_finish "$ISSUE" >> "$ARTIFACT"
    return $?
  fi
  printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$rc" >> "$ARTIFACT"
  verify_lib_result fail >> "$ARTIFACT"
  return 1
}

case "$MODE" in
  r1)
    NAME="R1-type-face.txt"
    ( cd "$REPO/backend" && heavy go test ./bindmsg -run "$BINDMSG_SELECTOR" \
        -count=1 -v -timeout 10m ) > "$WORK/r1.test.log" 2>&1
    TEST_RC=$?
    gtg_verify_log "$WORK/r1.test.log" "r1" > "$WORK/r1.guard.log" 2>&1 || TEST_RC=1
    {
      prov
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# toolchain=$TOOLCHAIN"
      echo "# 72 个类型错误面字段：结构体形探针（生产形状）+ FIELD_MATCH 自证 + 空 Field 兜底负例"
      grep -oE 'LABELS_3030=[0-9]+|LABEL_ASCII_LEAK=[0-9]+|TYPE_MSGS=[0-9]+|FIELD_MATCH=[0-9]+|DUAL_SPELLING_OK=[0-9]+|UNKNOWN_FALLBACK=[0-9]+|MAP_SHAPED_FALLBACK=[0-9]+' \
        "$WORK/r1.test.log"
      grep -E 'TESTS_EXECUTED=|TESTS_PASSED=|RESULT:' "$WORK/r1.guard.log" | sed 's/^/# bindmsg /'
      printf 'TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -40 "$WORK/r1.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'TEST_EXIT=0' 'LABELS_3030=72' 'TYPE_MSGS=72' 'FIELD_MATCH=72' \
      'DUAL_SPELLING_OK=72' 'LABEL_ASCII_LEAK=0' 'MAP_SHAPED_FALLBACK=1' 'UNKNOWN_FALLBACK=1' \
      '# bindmsg TESTS_PASSED=1' || RC=1
    ;;

  r2)
    NAME="R2-red-green.txt"
    RED_TREE="$REPO/tmp/wt-$ISSUE-red"
    git worktree remove --force "$RED_TREE" >/dev/null 2>&1 || true
    rm -rf "$RED_TREE"
    git worktree add --detach "$RED_TREE" "$WAVE_SHA" >/dev/null 2>&1 || {
      echo "INFRA:RED_WORKTREE_FAILED (base=$WAVE_SHA)" >&2
      exit 2
    }
    RED_TREE_HEAD="$(git -C "$RED_TREE" rev-parse HEAD)"

    # 红样：波次 commit 的提交态旧夹具（map 目标），同一选择器必须失败。
    ( cd "$RED_TREE/backend" && heavy go test ./bindmsg -run "$BINDMSG_SELECTOR" \
        -count=1 -v -timeout 10m ) > "$WORK/old.log" 2>&1
    OLD_EXIT=$?
    OLD_TYPE_MSGS="$(grep -oE 'TYPE_MSGS=[0-9]+' "$WORK/old.log" | head -1 | cut -d= -f2)"
    OLD_FALLBACK_ROWS="$(grep -cF 'type message = "参数不合法，请检查后重试"' "$WORK/old.log" || true)"

    # 绿样：只把本单测试文件拷进同一棵树，同一选择器必须通过。
    cp "$REPO/$BINDMSG_TEST" "$RED_TREE/$BINDMSG_TEST"
    ONLY_TEST_FILE_CHANGED=0
    CHANGED_IN_RED="$(git -C "$RED_TREE" diff --name-only | tr '\n' ' ')"
    [ "$CHANGED_IN_RED" = "$BINDMSG_TEST " ] && ONLY_TEST_FILE_CHANGED=1

    ( cd "$RED_TREE/backend" && heavy go test ./bindmsg -run "$BINDMSG_SELECTOR" \
        -count=1 -v -timeout 10m ) > "$WORK/new.log" 2>&1
    NEW_EXIT=$?
    gtg_require_ran "$WORK/new.log" "r2-new" > "$WORK/new.guard.log" 2>&1 || NEW_EXIT=1
    NEW_TYPE_MSGS="$(grep -oE 'TYPE_MSGS=[0-9]+' "$WORK/new.log" | head -1 | cut -d= -f2)"
    NEW_FIELD_MATCH="$(grep -oE 'FIELD_MATCH=[0-9]+' "$WORK/new.log" | head -1 | cut -d= -f2)"

    git worktree remove --force "$RED_TREE" >/dev/null 2>&1 || true
    git worktree prune >/dev/null 2>&1 || true

    {
      prov
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# toolchain=$TOOLCHAIN"
      echo "# 红绿隔离：同一波次 commit / 同一 -run 选择器，只替换夹具文件"
      printf 'WAVE_COMMIT=%s\n' "${WAVE_SHA:0:8}"
      printf 'RED_TREE_HEAD=%s\n' "$RED_TREE_HEAD"
      printf 'OLD_FIXTURE_EXIT=%s\n' "$OLD_EXIT"
      printf 'OLD_TYPE_MSGS=%s\n' "${OLD_TYPE_MSGS:-missing}"
      printf 'OLD_FALLBACK_ROWS=%s\n' "${OLD_FALLBACK_ROWS:-0}"
      printf 'NEW_FIXTURE_EXIT=%s\n' "$NEW_EXIT"
      printf 'NEW_TYPE_MSGS=%s\n' "${NEW_TYPE_MSGS:-missing}"
      printf 'NEW_FIELD_MATCH=%s\n' "${NEW_FIELD_MATCH:-missing}"
      printf 'ONLY_TEST_FILE_CHANGED=%s\n' "$ONLY_TEST_FILE_CHANGED"
      if [ "$OLD_EXIT" = "0" ] || [ "$NEW_EXIT" != "0" ] || [ "$ONLY_TEST_FILE_CHANGED" != "1" ]; then
        echo "--- old fixture output (tail) ---"
        tail -25 "$WORK/old.log"
        echo "--- new fixture output (tail) ---"
        tail -25 "$WORK/new.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'WAVE_COMMIT=c1082193' 'OLD_FIXTURE_EXIT=1' 'OLD_TYPE_MSGS=0' \
      'OLD_FALLBACK_ROWS=72' 'NEW_FIXTURE_EXIT=0' 'NEW_TYPE_MSGS=72' 'NEW_FIELD_MATCH=72' \
      'ONLY_TEST_FILE_CHANGED=1' || RC=1
    ;;

  r3)
    NAME="R3-package-regression.txt"
    ( cd "$REPO/backend" && heavy go test ./bindmsg -run '^Test' -count=1 -v -timeout 10m ) \
      > "$WORK/r3.test.log" 2>&1
    TEST_RC=$?
    gtg_require_ran "$WORK/r3.test.log" "r3" > "$WORK/r3.guard.log" 2>&1 || TEST_RC=1
    EXECUTED="$(sed -n 's/^TESTS_EXECUTED=//p' "$WORK/r3.guard.log" | head -1)"
    PASSED="$(sed -n 's/^TESTS_PASSED=//p' "$WORK/r3.guard.log" | head -1)"
    SKIPPED="$(sed -n 's/^TESTS_SKIPPED=//p' "$WORK/r3.guard.log" | head -1)"
    FAILED=$(( ${EXECUTED:-0} - ${PASSED:-0} - ${SKIPPED:-0} ))
    {
      prov
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# toolchain=$TOOLCHAIN"
      echo "# bindmsg 包级回归：既有 19 个用例（含 #2603/#2604/#2605/#2608/#2883/#3028）"
      printf 'PKG_TESTS_EXECUTED=%s\n' "${EXECUTED:-0}"
      printf 'PKG_TESTS_PASSED=%s\n' "${PASSED:-0}"
      printf 'PKG_TESTS_FAILED=%s\n' "$FAILED"
      printf 'TEST_EXIT=%s\n' "$TEST_RC"
      if [ "$TEST_RC" != "0" ]; then
        echo "--- go test output ---"
        tail -40 "$WORK/r3.test.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'PKG_TESTS_EXECUTED=19' 'PKG_TESTS_PASSED=19' 'PKG_TESTS_FAILED=0' || RC=1
    ;;

  r4)
    NAME="R4-legacy-contract.txt"
    LEDGER_DIR="$REPO/tmp/ledger-$ISSUE"
    rm -rf "$LEDGER_DIR"
    mkdir -p "$LEDGER_DIR"
    BEFORE_SHA="$(find "$REPO/docs/evidence/3030" -maxdepth 1 -type f -print0 \
      | sort -z | xargs -0 sha256sum | sed "s#$REPO/##")"
    ( cd "$REPO" && OUT_DIR="$LEDGER_DIR" GOTOOLCHAIN="$TOOLCHAIN" \
        bash scripts/verify-3030.sh r1 ) > "$WORK/legacy.log" 2>&1
    LEGACY_RC=$?
    LEDGER_ART="$LEDGER_DIR/R1-label-table.txt"
    LEGACY_TYPE_MSGS="$(grep -oE 'TYPE_MSGS=[0-9]+' "$LEDGER_ART" 2>/dev/null | head -1 | cut -d= -f2)"
    LEGACY_LABELS="$(grep -oE 'LABELS_3030=[0-9]+' "$LEDGER_ART" 2>/dev/null | head -1 | cut -d= -f2)"
    AFTER_SHA="$(find "$REPO/docs/evidence/3030" -maxdepth 1 -type f -print0 \
      | sort -z | xargs -0 sha256sum | sed "s#$REPO/##")"
    UNTOUCHED=0
    [ "$BEFORE_SHA" = "$AFTER_SHA" ] && UNTOUCHED=1
    {
      prov
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# toolchain=$TOOLCHAIN"
      echo "# #3030 R1 生成器（断言未改）在 tmp/ 隔离目录重跑：夹具修好后其台账断言重新可复现"
      printf 'LEGACY_R1_RC=%s\n' "$LEGACY_RC"
      printf 'LEGACY_TYPE_MSGS=%s\n' "${LEGACY_TYPE_MSGS:-missing}"
      printf 'LEGACY_LABELS_3030=%s\n' "${LEGACY_LABELS:-missing}"
      printf 'LEGACY_ARTIFACT_UNTOUCHED=%s\n' "$UNTOUCHED"
      if [ "$LEGACY_RC" != "0" ]; then
        echo "--- legacy generator output (tail) ---"
        tail -30 "$WORK/legacy.log"
      fi
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'LEGACY_R1_RC=0' 'LEGACY_TYPE_MSGS=72' 'LEGACY_LABELS_3030=72' \
      'LEGACY_ARTIFACT_UNTOUCHED=1' || RC=1
    ;;
esac

ARTIFACT="$OUT_DIR/$NAME"
# artifacts are committed evidence: keep them byte-stable and free of tmp paths
sed "s#$WORK#<work>#g" "$LOG" > "$ARTIFACT.raw"
mv "$ARTIFACT.raw" "$ARTIFACT"
# #3046/#3125：末行 RESULT 由 verify-lib 的合同对账产出（不再手写 PASS/FAIL）；
# 失败分支写 RESULT: FAIL（末行必须与退出码一致）。
lib_finish_artifact "$RC"
LIB_RC=$?
echo "ARTIFACT:$ARTIFACT"
sed -n '2,$p' "$ARTIFACT" | sed 's/^/  /'
if [ "$RC" = "0" ] && [ "$LIB_RC" = "0" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL (mode=$MODE rc=$RC lib=$LIB_RC)"
exit 1
