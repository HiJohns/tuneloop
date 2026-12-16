#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2773.sh — 证据生成器（#2773 IAM 孤儿台账：可发现、可清理）
#
# 口径（Accepted Plan）：
#   R1 迁移与启动校验（表 + modelsToValidate + 迁移工件 + down 可回滚）  → verify-2773.sh r1
#   R2 绑定失败写台账（500/orphan 语义不变 + upsert 去重）              → r2
#   R3 List 合并台账（source/reason + resolved 不出现 + 扫描行不丢）     → r3
#   R4 Purge 台账行（成功置 resolved / 失败保持 open / 非管理员 403）    → r4
#   R5 文档口径 + 面板静态接线 + ESLint                                  → r5
#   R6 全量 gate（独立 Issue 无 Parent → 全量 build + go test ./...）     → r6
#      （Round 1 audit B1：全量 gate 必须有执行者与可核验产物）
#
# 产物首行 provenance `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `# RESULT=PASS|FAIL`。
# 重命令（go build / go test）一律经 heavy-run.sh 取 host 锁（AGENTS #2651）。
# 测试库 = 一次性 PostgreSQL（POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433，不触达 dev/prod）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="efa7ca80beadf48c3b4a87203356f627794f350e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    echo "usage: $0 <r1..r6>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2773
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
API_DOC="docs/spec/api/api.md"
OPS_DOC="docs/ops/pending-user-orphan-cleanup.md"
UI_PAGE="frontend-pc/src/pages/System/UserManagement.jsx"

# 测试库：一次性 PostgreSQL（#2341 口径，不使用 jobmaster-postgres）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
# 构建临时目录必须落在项目 tmp/（系统 /tmp 为受限 tmpfs，会 disk quota exceeded）。
export TMPDIR="${TMPDIR:-$REPO/tmp/verify-$ISSUE-build}"
mkdir -p "$TMPDIR"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  # 证据必须锚定**最新**的 fix 提交（pre-ready P12：evidence.commit == latest fix commit）。
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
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

NAME=""
RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-migration.txt"
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r1.build.log" 2>&1
    BUILD_RC=$?
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestIAMOrphanMigration_2773' -count=1 -v -timeout 10m ) \
      > "$WORK/r1.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# 迁移 20261202001_iam_orphan_records + db.go 两处注册 + down/up 回滚"
      printf 'GO_BUILD=%s\n' "$BUILD_RC"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -oE '(TABLE_EXISTS|MODEL_REGISTERED|ARTIFACT_REGISTERED|DOWN_DROPPED)=[01]' "$WORK/r1.gotest.log" | tr '\n' ' ' | sed 's/ $/\n/'
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r1.gotest.log"
      if [ "$BUILD_RC" = "0" ] && [ "$TEST_RC" = "0" ]; then echo "R1_OK"; else echo "R1_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R1_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_BUILD=0' 'GO_TEST_EXIT=0' 'TABLE_EXISTS=1' 'MODEL_REGISTERED=1' \
      'ARTIFACT_REGISTERED=1' 'DOWN_DROPPED=1' || RC=1
    ;;
  r2)
    NAME="R2-ledger-write.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestIAMOrphanLedger(Write|LocalTxFailed)_2773' -count=1 -v -timeout 15m ) \
      > "$WORK/r2.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# fake IAM：create 200 / bind 404 或 200 / purge 403 → CreateUser 500 + data.orphan + 台账 upsert"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -oE '(LOCAL_TX_)?(HTTP_STATUS|ORPHAN_FLAG|LEDGER_ROWS|REASON|LEDGER_STATUS|DEDUP_ROWS)=[A-Za-z0-9_]+' "$WORK/r2.gotest.log" | tr '\n' ' ' | sed 's/ $/\n/'
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r2.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R2_OK"; else echo "R2_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R2_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'HTTP_STATUS=500' 'ORPHAN_FLAG=1' 'LEDGER_ROWS=1' \
      'REASON=bind_failed' 'DEDUP_ROWS=1' 'LOCAL_TX_HTTP_STATUS=500' 'LOCAL_TX_ORPHAN_FLAG=1' \
      'LOCAL_TX_LEDGER_ROWS=1' 'LOCAL_TX_REASON=local_tx_failed' 'LOCAL_TX_LEDGER_STATUS=open' \
      'LOCAL_TX_DEDUP_ROWS=1' || RC=1
    ;;
  r3)
    NAME="R3-list-merge.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestIAMOrphanListMerge_2773' -count=1 -v -timeout 15m ) \
      > "$WORK/r3.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# 台账 open 行 + IAM 扫描行（同一次 List）；resolved 行不出现"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -oE '(LEDGER_IN_LIST|SOURCE_LEDGER|REASON_READABLE|SCAN_ROW_KEPT|RESOLVED_HIDDEN)=[0-9]+' "$WORK/r3.gotest.log" | tr '\n' ' ' | sed 's/ $/\n/'
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r3.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R3_OK"; else echo "R3_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R3_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'LEDGER_IN_LIST=1' 'SOURCE_LEDGER=1' 'REASON_READABLE=1' \
      'SCAN_ROW_KEPT=1' 'RESOLVED_HIDDEN=1' || RC=1
    ;;
  r4)
    NAME="R4-purge-resolve.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestIAMOrphan(PurgeLedger|ResolveGuard)_2773' -count=1 -v -timeout 15m ) \
      > "$WORK/r4.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# 台账 open 行：purge 成功置 resolved / IAM 403 保持 open / 非 system_admin 403"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -oE '(PURGED|STATUS_RESOLVED|RESOLVED_BY_SET|SECOND_LIST_EMPTY|FAIL_KEEPS_OPEN|FAIL_REASON_RETURNED|NON_ADMIN_403|NON_ADMIN_CODE|RESOLVE_GUARD_MISSING|RESOLVE_GUARD_CLOSED|RESOLVE_GUARD_UNTOUCHED)=[0-9]+' "$WORK/r4.gotest.log" | tr '\n' ' ' | sed 's/ $/\n/'
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r4.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R4_OK"; else echo "R4_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R4_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'PURGED=1' 'STATUS_RESOLVED=1' 'RESOLVED_BY_SET=1' \
      'SECOND_LIST_EMPTY=1' 'FAIL_KEEPS_OPEN=1' 'NON_ADMIN_403=1' \
      'RESOLVE_GUARD_MISSING=1' 'RESOLVE_GUARD_CLOSED=1' 'RESOLVE_GUARD_UNTOUCHED=1' || RC=1
    ;;
  r5)
    NAME="R5-docs-ui.txt"
    API_FIELDS=0
    if grep -Fq 'list[].source' "$REPO/$API_DOC" && grep -Fq 'list[].reason' "$REPO/$API_DOC" \
      && grep -Fq 'iam_orphan_records' "$REPO/$API_DOC"; then
      API_FIELDS=1
    fi
    OPS_FLOW=0
    if grep -Fq 'iam_orphan_records' "$REPO/$OPS_DOC" \
      && grep -Fq "status = 'resolved'" "$REPO/$OPS_DOC" \
      && grep -Fq 'bind_failed' "$REPO/$OPS_DOC"; then
      OPS_FLOW=1
    fi
    UI_COLUMNS="$(grep -cE "title: '(来源|原因)'" "$REPO/$UI_PAGE" || true)"
    UI_LEDGER_BRANCH=0
    grep -Fq "r.source === 'ledger'" "$REPO/$UI_PAGE" && UI_LEDGER_BRANCH=1
    ( cd "$REPO/frontend-pc" && npx eslint src/pages/System/UserManagement.jsx ) > "$WORK/r5.lint.log" 2>&1
    LINT_EXIT=$?
    LINT_ERRORS="$(grep -c ' error ' "$WORK/r5.lint.log" || true)"
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# api.md 契约字段 + 运维台账流程 + PC 面板两列（static）+ ESLint"
      printf 'API_FIELDS=%s\n' "$API_FIELDS"
      printf 'OPS_FLOW=%s\n' "$OPS_FLOW"
      printf 'UI_COLUMNS=%s\n' "$UI_COLUMNS"
      printf 'UI_LEDGER_BRANCH=%s\n' "$UI_LEDGER_BRANCH"
      printf 'LINT_EXIT=%s\n' "$LINT_EXIT"
      printf 'LINT_ERRORS=%s\n' "$LINT_ERRORS"
      if [ "$API_FIELDS" = "1" ] && [ "$OPS_FLOW" = "1" ] && [ "$UI_COLUMNS" = "2" ] \
        && [ "$UI_LEDGER_BRANCH" = "1" ] && [ "$LINT_EXIT" = "0" ] && [ "$LINT_ERRORS" = "0" ]; then
        echo "R5_OK"
      else
        echo "R5_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R5_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'API_FIELDS=1' 'OPS_FLOW=1' 'UI_COLUMNS=2' 'UI_LEDGER_BRANCH=1' \
      'LINT_EXIT=0' 'LINT_ERRORS=0' || RC=1
    ;;
  r6)
    # Round 1 audit B1：本单为独立 Issue（body 无 Parent），全量 gate 必须由本单
    # 自己的证据承担（不得写成「由 pre-ready P5/批次承担」）。产物落
    # docs/evidence/2773/full-gate.txt：首行 provenance + build exit + 全量计数，
    # 并以 claim-base（origin/develop 基线）做失败集差分（仓库既有 P5 口径）：
    # 本环境测试库未按迁移链构建，`database` P4 用例在基线即失败，故 PASS 判据是
    # FULL_GATE_NEW_FAILURES=0（HEAD 失败集 ⊆ 基线失败集），而非 FAIL_COUNT=0。
    NAME="full-gate.txt"
    GATE_RUN="${GATE_RUN:-$HOME/.config/opencode/scripts/gate-run.sh}"
    GATE_CMD="${GATE_CMD:-cd backend && go build ./... && go test ./... -count=1 -timeout 20m -p 1}"
    GATE_ADAPTER="${GATE_ADAPTER:-generic}"
    [ -x "$GATE_RUN" ] || { echo "FATAL: gate-run.sh not executable: $GATE_RUN" >&2; exit 2; }

    BASE_REF="${BASELINE_REF:-$(jq -r '.base_sha // empty' "$REPO/$EVIDENCE_DIR/claim-base.json" 2>/dev/null || true)}"
    [ -n "$BASE_REF" ] || BASE_REF="$(git merge-base "$HEAD_SHA" origin/develop)"
    BASE_SHA="$(git rev-parse "${BASE_REF}^{commit}")"
    git merge-base --is-ancestor "$BASE_SHA" "$HEAD_SHA" || { echo "FATAL: baseline not ancestor of HEAD" >&2; exit 3; }

    # 1) 显式 build 退出码（combined 命令里 build 失败会短路 test）。
    ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r6.build.log" 2>&1
    BUILD_RC=$?

    # 2) HEAD 全量 gate（gate-run.sh：heavy-lock + 结果缓存）。缓存命中时 gate-run
    #    不落日志，而本产物需要 build exit + ok/FAIL 计数；HEAD_LOG_GENERATED 会记录
    #    本次是否真的生成了日志（=0 时 R6 直接判失败，绝不静默用 0 计数）。
    START=$(date +%s)
    bash "$GATE_RUN" --repo "$REPO" --commit "$HEAD_SHA" --command "$GATE_CMD" \
      --adapter "$GATE_ADAPTER" --output "$WORK/r6.head.json" --log "$WORK/r6.head.log"
    HEAD_RC=$?
    DUR_HEAD=$(( $(date +%s) - START ))

    # 3) 基线全量 gate（同一命令、同一工作树外的新检出）。
    BASE_WT="$WORK/wt-baseline"
    START=$(date +%s)
    if git worktree add --detach "$BASE_WT" "$BASE_SHA" > "$WORK/r6.basewt.log" 2>&1; then
      bash "$GATE_RUN" --repo "$BASE_WT" --commit "$BASE_SHA" --command "$GATE_CMD" \
        --adapter "$GATE_ADAPTER" --output "$WORK/r6.base.json" --log "$WORK/r6.base.log"
      BASE_RC=$?
      git worktree remove --force "$BASE_WT" >/dev/null 2>&1 || true
    else
      BASE_RC=2
    fi
    DUR_BASE=$(( $(date +%s) - START ))

    fail_set() { # logfile [jsonfile]
      local logf=$1 jsonf=${2:-}
      {
        if [ -s "$logf" ]; then
          grep -E '^--- FAIL:' "$logf" 2>/dev/null | sed -E 's/^--- FAIL: ([^ ]+).*/TEST:\1/'
          grep -E '^FAIL[[:space:]]' "$logf" 2>/dev/null | sed -E 's/^FAIL[[:space:]]+([^[:space:]]+).*/PKG:\1/'
          grep -E '^panic:' "$logf" 2>/dev/null | sed 's/^/PANIC:/'
        elif [ -n "$jsonf" ] && [ -s "$jsonf" ]; then
          # gate-run 命中缓存时不落日志：改用结果 JSON 的 failures 列表（同源解析产物）。
          jq -r '.failures[]?' "$jsonf" 2>/dev/null | while IFS= read -r fl; do
            case "$fl" in
              '--- FAIL: '*)
                printf 'TEST:%s\n' "$(printf '%s' "${fl#--- FAIL: }" | sed -E 's/ \([0-9.]+s\)$//' | awk '{print $1}')"
                ;;
              FAIL[[:space:]]*)
                printf 'PKG:%s\n' "$(printf '%s' "$fl" | awk '{print $2}')"
                ;;
              panic:*)
                printf 'PANIC:%s\n' "${fl#panic:}"
                ;;
            esac
          done
        fi
      } | sort -u
    }
    HEAD_SET="$(fail_set "$WORK/r6.head.log" "$WORK/r6.head.json")"
    BASE_SET="$(fail_set "$WORK/r6.base.log" "$WORK/r6.base.json")"
    NEW_FAILS="$(comm -13 <(printf '%s\n' "$BASE_SET") <(printf '%s\n' "$HEAD_SET") | grep . || true)"

    count_lines() { printf '%s\n' "$1" | grep -c . || true; }
    HEAD_SET_N="$(count_lines "$HEAD_SET")"
    BASE_SET_N="$(count_lines "$BASE_SET")"
    NEW_N="$(count_lines "$NEW_FAILS")"
    FAILS="$(grep -cE '^--- FAIL:' "$WORK/r6.head.log" 2>/dev/null || true)"
    FAIL_PKGS="$(grep -cE '^FAIL[[:space:]]' "$WORK/r6.head.log" 2>/dev/null || true)"
    PANICS="$(grep -c '^panic:' "$WORK/r6.head.log" 2>/dev/null || true)"
    OKS="$(grep -cE '^ok[[:space:]]+tuneloop-backend/' "$WORK/r6.head.log" 2>/dev/null || true)"
    for tok in FAILS FAIL_PKGS PANICS OKS; do
      eval "v=\${$tok}"; [ -n "$v" ] || eval "$tok=0"
    done
    GATE_SOURCE="run"
    [ -f "$WORK/r6.head.json" ] && GATE_SOURCE="$(jq -r '.source // "run"' "$WORK/r6.head.json" 2>/dev/null || echo run)"
    BASE_GATE_SOURCE="run"
    [ -f "$WORK/r6.base.json" ] && BASE_GATE_SOURCE="$(jq -r '.source // "run"' "$WORK/r6.base.json" 2>/dev/null || echo run)"
    HEAD_LOG_OK=1
    [ -s "$WORK/r6.head.log" ] || HEAD_LOG_OK=0

    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'TESTED_TREE=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# 独立 Issue 全量 gate：backend go build ./... + go test ./...（gate-run.sh heavy-lock；基线差分判 PASS）"
      printf 'COMMAND=%s\n' "$GATE_CMD"
      printf 'GATE_SOURCE=%s\n' "$GATE_SOURCE"
      printf 'HEAD_LOG_GENERATED=%s\n' "$HEAD_LOG_OK"
      printf 'GO_BUILD_RC=%s\n' "$BUILD_RC"
      printf 'FULL_SUITE_EXIT=%s\n' "$HEAD_RC"
      printf 'FAIL_COUNT=%s\n' "$FAILS"
      printf 'FAIL_PACKAGE_COUNT=%s\n' "$FAIL_PKGS"
      printf 'PANIC_COUNT=%s\n' "$PANICS"
      printf 'OK_PACKAGES=%s\n' "$OKS"
      printf 'DURATION_SEC=%s\n' "$DUR_HEAD"
      printf 'BASELINE=%s\n' "$BASE_SHA"
      printf 'BASELINE_GATE_SOURCE=%s\n' "$BASE_GATE_SOURCE"
      printf 'BASELINE_FULL_SUITE_EXIT=%s\n' "$BASE_RC"
      printf 'BASELINE_FAIL_COUNT=%s\n' "$BASE_SET_N"
      printf 'HEAD_FAIL_COUNT=%s\n' "$HEAD_SET_N"
      printf 'FULL_GATE_NEW_FAILURES=%s\n' "$NEW_N"
      printf 'NEW_FAILURES=%s\n' "$(printf '%s' "$NEW_FAILS" | tr '\n' ',' )"
      printf 'BASELINE_DURATION_SEC=%s\n' "$DUR_BASE"
      printf 'HEAD_FAILURES=%s\n' "$(printf '%s' "$HEAD_SET" | tr '\n' ',')"
      printf 'BASELINE_FAILURES=%s\n' "$(printf '%s' "$BASE_SET" | tr '\n' ',')"
      if [ "$BUILD_RC" = "0" ] && [ "$NEW_N" = "0" ] && [ "$PANICS" = "0" ] \
        && [ "$OKS" -gt 0 ] && [ "$BASE_RC" != "2" ] && [ "$HEAD_LOG_OK" = "1" ]; then
        echo "R6_OK"
      else
        echo "R6_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R6_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_BUILD_RC=0' 'FULL_GATE_NEW_FAILURES=0' 'PANIC_COUNT=0' \
      'HEAD_LOG_GENERATED=1' || RC=1
    ;;
esac

if [ "$RC" = "0" ]; then
  echo "# RESULT=PASS" >> "$LOG"
else
  echo "# RESULT=FAIL" >> "$LOG"
fi

ART="$OUT_DIR/$NAME"
cp "$LOG" "$ART"
echo "ARTIFACT=$ART"
if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >&2
  exit 1
fi
echo "RESULT: PASS ($MODE)"
