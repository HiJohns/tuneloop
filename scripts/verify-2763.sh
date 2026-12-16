#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2763.sh — 证据生成器（#2763 积分政策三级端点 scope 解析）
#
# 行定义（Accepted Plan #2763 §Evidence Contract / Decision Lock D1–D7）：
#   r1  路径矩阵（12 条，纯函数，无数据库）      → docs/evidence/2763/R1-path-parser.txt
#   r2  生产形态路由（Group("/api")）三级端点     → docs/evidence/2763/R2-scope-routes.txt
#   r3  既有 2251 商户隔离 / 2639 文案零回归      → docs/evidence/2763/R3-regression.txt
#   r4  编译 / gofmt / 编译冒烟 / 同类静态扫描    → docs/evidence/2763/R4-build-scan.txt
#
# 用法：bash scripts/verify-2763.sh <r1|r2|r3|r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# 重命令一律经 heavy-run.sh 取锁（锁只覆盖单条命令）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="9f3aff10e8204b57ce06d816891bdc8b0535f56c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="9f3aff10e8204b57ce06d816891bdc8b0535f56c"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2763
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

POLICY_GO="backend/handlers/points_policy.go"
NEW_TEST="backend/handlers/points_policy_scope_2763_test.go"

# 测试库：一次性 PostgreSQL（#2341 口径，不使用 jobmaster-postgres）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2763}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export TMPDIR="${TMPDIR:-$REPO/tmp/gotmp}"
export GOTMPDIR="${GOTMPDIR:-$REPO/tmp/gotmp}"
mkdir -p "$TMPDIR"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
LOG="$(mktemp "$OUT_DIR/.verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 1800 -- "$@"; else "$@"; fi
}

# 产物只保留 token 与顶层 PASS/FAIL 行；不写入裸命令行（避免 P20 误判本地全量）。
require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

run_go_handlers() { # -run 正则 日志文件
  local run_re=$1 out=$2
  ( cd backend && heavy go test ./handlers -run "$run_re" -count=1 -v -timeout 600s ) > "$out" 2>&1
  echo $?
}

RC=0

case "$MODE" in
r1)
  rc="$(run_go_handlers '^TestScopeTypeFromPath2763$' "$LOG")"
  echo "GO_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "GO_TEST_EXIT=0" "SCOPE_PATH_CASES=12" "SCOPE_PATH_FAILED=0" \
    "API_PREFIX_STRIPPED=1" "FALSE_PREFIX_REJECTED=1" "LEGACY_FORM_STILL_OK=1"
  finish "R1-path-parser.txt"
  ;;
r2)
  rc="$(run_go_handlers '^TestPointsPolicyScopeRoutes2763$' "$LOG")"
  echo "GO_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" \
    "ADMIN_LIST_STATUS=200" \
    "ADMIN_LIST_CODE=20000" \
    "ADMIN_CREATE_STATUS=200" \
    "ADMIN_CREATE_SCOPE=system" \
    "BIND_AFTER_SCOPE_CODE=40002" \
    "BIND_AFTER_SCOPE_MSG=参数不合法：有效天数类型不正确" \
    "MERCHANT_LIST_ONLY_OWN=1" \
    "MERCHANT_CROSS_PUT_STATUS=404" \
    "SITE_LIST_STATUS=200" \
    "GO_TEST_EXIT=0"
  finish "R2-scope-routes.txt"
  ;;
r3)
  rc="$(run_go_handlers '^(TestPointsPolicies_SharedTenantIsolation_2251|TestErrorMessages2639)$' "$LOG")"
  echo "GO_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1

  passed="$(grep -cE '^--- PASS: ' "$LOG")"
  failed="$(grep -cE '^--- FAIL: ' "$LOG")"
  echo "REGRESSION_PASSED=$passed" >> "$LOG"
  echo "REGRESSION_FAILED=$failed" >> "$LOG"

  require_tokens "$LOG" "GO_TEST_EXIT=0" "REGRESSION_PASSED=2" "REGRESSION_FAILED=0" \
    "--- PASS: TestPointsPolicies_SharedTenantIsolation_2251" "--- PASS: TestErrorMessages2639"
  finish "R3-regression.txt"
  ;;
r4)
  # 1) 全包编译
  ( cd backend && heavy go build ./... ) > "$LOG" 2>&1
  build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1

  # 2) gofmt（2 个实现/测试文件）
  fmt_out="$(gofmt -l "$POLICY_GO" "$NEW_TEST" 2>&1)"
  if [ -n "$fmt_out" ]; then
    echo "GOFMT_DIFF=$(printf '%s\n' "$fmt_out" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$fmt_out" >> "$LOG"
    RC=1
  else
    echo "GOFMT_DIFF=0" >> "$LOG"
  fi

  # 3) 编译冒烟（-run '^$' 不执行用例）
  ( cd backend && heavy go test ./handlers -run '^$' -count=1 -timeout 600s ) >> "$LOG" 2>&1
  smoke_rc=$?
  echo "COMPILE_SMOKE_EXIT=$smoke_rc" >> "$LOG"
  [ "$smoke_rc" = "0" ] || RC=1

  # 4) 同类静态扫描（token 由 git grep 推导，不写死）
  # 生产调用点口径：排除 *_test.go（测试里的解析断言不是 handler 调用点）。
  scan_paths=('backend/**/*.go' ':(exclude)backend/**/*_test.go')
  fn_defs="$(git grep -c "func scopeTypeFromPath(" -- "${scan_paths[@]}" | awk -F: '{s+=$NF} END {print s+0}')"
  callsites="$(git grep -o "scopeTypeFromPath(" -- "${scan_paths[@]}" | wc -l | tr -d ' ')"
  callsites=$((callsites - fn_defs))
  legacy="$(git grep -c "scopeTypeFromPath(c.Request.URL.Path)" -- "${scan_paths[@]}" | awk -F: '{s+=$NF} END {print s+0}')"
  echo "SCOPE_FN_DEFS=$fn_defs" >> "$LOG"
  echo "SCOPE_CALLSITES=$callsites" >> "$LOG"
  echo "LEGACY_RAW_PATH_CALLS=$legacy" >> "$LOG"

  require_tokens "$LOG" "BUILD_EXIT=0" "GOFMT_DIFF=0" "COMPILE_SMOKE_EXIT=0" \
    "SCOPE_FN_DEFS=1" "SCOPE_CALLSITES=3" "LEGACY_RAW_PATH_CALLS=0"
  finish "R4-build-scan.txt"
  ;;
esac
