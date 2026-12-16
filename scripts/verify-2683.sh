#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2683.sh — 证据生成器（#2683 请求期/后台期数据库连接前置守卫）
#
# 用法：bash scripts/verify-2683.sh <r1..r6>
#   r1 docs/evidence/2683/R1-guard-contract.txt      守卫契约：500/50001/message/日志 token/handler 未执行/handlerDB 对拍
#   r2 docs/evidence/2683/R2-static-passthrough.txt  非 /api（静态 + SPA fallback）不被拦截
#   r3 docs/evidence/2683/R3-domain-sweep.txt        12 域真实 handler 负例 + 无守卫红样本 panic 计数
#   r4 docs/evidence/2683/R4-background-nilsafe.txt  3 个后台服务 nil 启动不 panic、Stop() 不阻塞 + 静态取连接方式
#   r5 docs/evidence/2683/R5-inventory.txt           全量调用点清单 + 域分组 + 迁移计数 + 接线断言
#   r6 docs/evidence/2683/R6-go-gate.txt             build / gofmt / vet / 定向测试 / middleware 既有套件
#
# 口径（#2683 R2 修订 D13）：**不跑 go test ./...**（任何 -timeout 都不豁免）；
# 全包编译由 go build ./... + go vet ./...（含测试文件类型检查）承担，全量回归归
# pre-ready P5 baseline 差分。
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<40位> # dirty=false`
# 重命令一律经 heavy-run.sh 取锁（#135）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="da2b6267721cafc5b3781a9bdb4f664c02009101"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="da2b6267721cafc5b3781a9bdb4f664c02009101"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    echo "usage: $0 <r1..r6>" >&2
    exit 2
    ;;
esac

case ":$PATH:" in
  *":/usr/local/go/bin:"*) ;;
  *) [ -d /usr/local/go/bin ] && PATH="/usr/local/go/bin:$PATH" && export PATH ;;
esac
case ":$PATH:" in
  *":$HOME/bin:"*) ;;
  *) [ -d "$HOME/bin" ] && PATH="$HOME/bin:$PATH" && export PATH ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2683
HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || {
  echo "FATAL: FIX_REF $FIX_SHA is not an ancestor of HEAD $HEAD_SHA" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
EVIDENCE_DIR="docs/evidence/$ISSUE"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)${EVIDENCE_DIR}")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # file tokens...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
  return 0
}

go_test_2683() { # run-regex out
  local re="$1" out="$2"
  ( cd "$REPO/backend" && heavy go test . -run "$re" -count=1 -v -timeout 15m ) > "$out" 2>&1
  return $?
}

emit_tokens() { # file regex
  grep -E "$2" "$1" | sed 's/^[[:space:]]*//' || true
}

NAME=""
RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-guard-contract.txt"
    go_test_2683 'TestGuardContract2683' "$WORK/r1.test.log"; TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# 生产接线 newAPIGroup + RequireDatabase（database.SetDB(nil)）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      emit_tokens "$WORK/r1.test.log" '^(GUARD|HANDLER_NOT_CALLED|CONTRACT_MATCH)[A-Z_]*='
      [ "$TEST_RC" = "0" ] && echo "R1_OK" || echo "R1_FAIL"
    } > "$LOG" 2>&1
    grep -q '^R1_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'GUARD_HTTP=500' 'GUARD_CODE=50001' 'GUARD_MESSAGE_OK=1' \
      'GUARD_LOG_HIT=1' 'HANDLER_NOT_CALLED=1' 'CONTRACT_MATCH=1' || RC=1
    ;;
  r2)
    NAME="R2-static-passthrough.txt"
    go_test_2683 'TestNonAPIPassthrough2683' "$WORK/r2.test.log"; TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# 引擎级 /uploads 静态路由 + NoRoute（SPA fallback）不经 /api 组"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      emit_tokens "$WORK/r2.test.log" '^(NONAPI|GUARD_SCOPE)[A-Z_]*='
      [ "$TEST_RC" = "0" ] && echo "R2_OK" || echo "R2_FAIL"
    } > "$LOG" 2>&1
    grep -q '^R2_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'NONAPI_HTTP=200' 'NONAPI_BODY=ok' 'GUARD_SCOPE_API_ONLY=1' || RC=1
    ;;
  r3)
    NAME="R3-domain-sweep.txt"
    go_test_2683 'TestDomainSweep2683' "$WORK/r3.test.log"; TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# 12 域真实 handler：绿样挂 newAPIGroup 守卫，红样同批 handler 不挂守卫"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      emit_tokens "$WORK/r3.test.log" '^(DOMAINS_|GUARDED_PANIC|UNGUARDED_PANIC|DOMAIN_)[A-Z0-9_]*='
      [ "$TEST_RC" = "0" ] && echo "R3_OK" || echo "R3_FAIL"
    } > "$LOG" 2>&1
    grep -q '^R3_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'DOMAINS_TOTAL=12' 'DOMAINS_OK=12' 'GUARDED_PANIC=0' \
      'UNGUARDED_PANIC=12' 'DOMAIN_HTTP_500=12' 'DOMAIN_CODE_50001=12' 'DOMAIN_LOG_HITS_GE_12=1' || RC=1
    ;;
  r4)
    NAME="R4-background-nilsafe.txt"
    go_test_2683 'TestBackgroundServices2683' "$WORK/r4.test.log"; TEST_RC=$?
    # 静态：3 个后台文件 + public.go:resolveTenantName 异步分支的取连接方式
    BG_GETDB=0
    BG_NILSAFE=0
    for f in reserved_order_scheduler.go logistics_monitor.go auto_confirm.go; do
      n="$(git grep -o 'database\.GetDB()' -- "backend/handlers/$f" 2>/dev/null | wc -l | tr -d ' ')"
      s="$(git grep -o 'database\.GetDBOrNil()' -- "backend/handlers/$f" 2>/dev/null | wc -l | tr -d ' ')"
      BG_GETDB=$((BG_GETDB + n))
      [ "$s" -ge 1 ] && BG_NILSAFE=$((BG_NILSAFE + 1))
    done
    RESOLVE_BODY="$(awk '/^func resolveTenantName\(/{f=1} f{print} f&&/^}/{exit}' backend/handlers/public.go)"
    grep -Fq 'database.GetDB()' <<<"$RESOLVE_BODY" && BG_GETDB=$((BG_GETDB + 1))
    grep -Fq 'database.GetDBOrNil()' <<<"$RESOLVE_BODY" && BG_NILSAFE=$((BG_NILSAFE + 1))
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# database.SetDB(nil)：AutoConfirmService / LogisticsMonitor / StartReservedOrderScheduler"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      emit_tokens "$WORK/r4.test.log" '^(AUTOCONFIRM|LOGISTICS|RESERVED|START_PANIC)[A-Z_]*='
      printf 'BACKGROUND_GETDB=%s\n' "$BG_GETDB"
      printf 'BACKGROUND_GETDBOR_NIL=%s\n' "$BG_NILSAFE"
      [ "$TEST_RC" = "0" ] && echo "R4_OK" || echo "R4_FAIL"
    } > "$LOG" 2>&1
    grep -q '^R4_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'AUTOCONFIRM_SKIP=1' 'AUTOCONFIRM_STOP_OK=1' \
      'LOGISTICS_SKIP=1' 'LOGISTICS_STOP_OK=1' 'RESERVED_SKIP=1' 'START_PANIC=0' \
      'BACKGROUND_GETDB=0' 'BACKGROUND_GETDBOR_NIL=4' || RC=1
    ;;
  r5)
    NAME="R5-inventory.txt"
    bash scripts/inventory-2683.sh > "$WORK/r5.inventory.log" 2>&1; INV_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# scripts/inventory-2683.sh（git grep 清单 + 12 域分组 + 迁移计数 + 接线断言）"
      printf 'INVENTORY_EXIT=%s\n' "$INV_RC"
      cat "$WORK/r5.inventory.log"
    } > "$LOG" 2>&1
    [ "$INV_RC" = "0" ] || RC=1
    require_tokens "$LOG" 'INVENTORY_EXIT=0' 'FINAL_SITES=444' 'FINAL_FILES=96' 'MIGRATED=4' \
      'UNCLASSIFIED=0' 'DOMAIN_COUNT=12' 'GUARD_WIRED=1' 'API_ROUTES_OUTSIDE_API=0' \
      'TEST_FIXTURE_EXCLUDED=1' 'INVENTORY_OK' || RC=1
    ;;
  r6)
    NAME="R6-go-gate.txt"
    GO_FILES=(backend/middleware/database_guard.go backend/main.go backend/main_2683_test.go
      backend/handlers/auto_confirm.go backend/handlers/logistics_monitor.go
      backend/handlers/reserved_order_scheduler.go backend/handlers/public.go)
    GOFMT_DIFF="$(gofmt -l "${GO_FILES[@]}" 2>/dev/null | wc -l | tr -d ' ')"

    # 一次 host 锁内顺序执行（与 pre-ready gate 的 build+test 同形），逐步骤打印退出码，
    # 保证每一步的 token 都来自它自己的真实退出码（不因前一步失败而伪造 0/1）。
    cat > "$WORK/r6.steps.sh" <<'STEPS'
set +e
cd backend || exit 2
go build ./...                        ; echo "STEP_BUILD_RC=$?"
go vet ./...                          ; echo "STEP_VET_RC=$?"
go test . -run '2683' -count=1 -v -timeout 15m ; echo "STEP_TARGET_RC=$?"
go test ./middleware -run 'Test' -count=1 -timeout 15m ; echo "STEP_MID_RC=$?"
exit 0
STEPS
    heavy bash "$WORK/r6.steps.sh" > "$WORK/r6.steps.log" 2>&1
    build_rc() { sed -n 's/^STEP_BUILD_RC=//p' "$WORK/r6.steps.log" | tail -1; }
    vet_rc() { sed -n 's/^STEP_VET_RC=//p' "$WORK/r6.steps.log" | tail -1; }
    target_rc() { sed -n 's/^STEP_TARGET_RC=//p' "$WORK/r6.steps.log" | tail -1; }
    mid_rc() { sed -n 's/^STEP_MID_RC=//p' "$WORK/r6.steps.log" | tail -1; }
    BUILD_RC="$(build_rc)"; VET_RC="$(vet_rc)"; TARGET_RC="$(target_rc)"; MID_RC="$(mid_rc)"

    # 全包（含测试文件）编译冒烟由 go build + go vet 共同覆盖（#2683 D13 禁 go test ./...）。
    COMPILE_SMOKE=1
    { [ "$BUILD_RC" = "0" ] && [ "$VET_RC" = "0" ]; } || COMPILE_SMOKE=0

    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# go build ./... + gofmt + go vet ./... + 定向测试 + middleware 包级既有套件"
      printf 'GO_BUILD_OK=%s\n' "$([ "$BUILD_RC" = "0" ] && echo 1 || echo 0)"
      printf 'GOFMT_DIFF=%s\n' "$GOFMT_DIFF"
      printf 'GO_VET_OK=%s\n' "$([ "$VET_RC" = "0" ] && echo 1 || echo 0)"
      printf 'GO_COMPILE_SMOKE_OK=%s\n' "$COMPILE_SMOKE"
      printf 'TARGETED_TESTS_OK=%s\n' "$([ "$TARGET_RC" = "0" ] && echo 1 || echo 0)"
      printf 'MIDDLEWARE_SUITE_OK=%s\n' "$([ "$MID_RC" = "0" ] && echo 1 || echo 0)"
      printf 'SKIP_FULL_TEST_SUITE=1 # D13：全量回归归 pre-ready P5 baseline 差分\n'
      printf 'STEP_RCS build=%s vet=%s targeted=%s middleware=%s\n' \
        "${BUILD_RC:-missing}" "${VET_RC:-missing}" "${TARGET_RC:-missing}" "${MID_RC:-missing}"
      echo "--- gofmt -l ---"
      gofmt -l "${GO_FILES[@]}" 2>/dev/null || true
      echo "--- targeted tests ---"
      grep -E '^(--- )?(PASS|FAIL|ok|GUARD_|DOMAINS_|AUTOCONFIRM_|LOGISTICS_|RESERVED_)' "$WORK/r6.steps.log" \
        | sed 's/^[[:space:]]*//' || true
      echo "--- build/vet/middleware diagnostics (non-empty lines only) ---"
      grep -vE '^STEP_[A-Z_]+_RC=' "$WORK/r6.steps.log" \
        | grep -vE '^(GUARD|DOMAINS|AUTOCONFIRM|LOGISTICS|RESERVED)_' \
        | grep -vE '^(--- )?(PASS|FAIL|ok )' | grep -v '^$' | tail -20 || true
      echo "R6_OK"
    } > "$LOG" 2>&1
    require_tokens "$LOG" 'GO_BUILD_OK=1' 'GOFMT_DIFF=0' 'GO_VET_OK=1' 'GO_COMPILE_SMOKE_OK=1' \
      'TARGETED_TESTS_OK=1' 'MIDDLEWARE_SUITE_OK=1' 'R6_OK' || RC=1
    ;;
esac

cat "$LOG"
echo
if [ "${RC:-0}" = "0" ]; then
  printf 'RESULT=%s PASS artifact=%s\n' "${MODE^^}" "$NAME"
else
  printf 'RESULT=%s FAIL artifact=%s\n' "${MODE^^}" "$NAME"
fi
exit "$RC"
