#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2955.sh — 证据生成器（#2955 接线品牌配置端点）
#
# 用法：bash scripts/verify-2955.sh <r1|r2|r3> [--dry-run]
#   r1  docs/evidence/2955/R1-wiring-contract.txt  生产注册树含 GET /api/common/brand-config
#                                                  + 真实 HTTP 200 / code=20000 / 4 字段
#   r2  docs/evidence/2955/R2-contract-negative.txt 未知 client_id 回落 default、无 id 泄漏
#                                                  + 红样（响应改回直出结构体 → 键集合断言必须 FAIL）
#   r3  docs/evidence/2955/R3-build-gate.txt      go build / go vet ./handlers / 编译冒烟
#                                                  + api-endpoint-check（OK=1 UNKNOWN=0 TOTAL=1）
#
# 约定（Accepted Plan Rev.1）：
#   * 生产注册树：测试走 `setupAPIRoutes`（与 main.go 同一装配函数），db 用一次性 PG；
#     只测 handler 的 test-only router 不被接受（#2879 教训）。
#   * 重命令（go build / go vet / go test）经 heavy-run.sh 取锁，锁只覆盖单条命令。
#   * DB 指向一次性测试库（默认 tuneloop_test_2955，测试自举创建），拒绝非 tuneloop_test_* 名称。
#   * Provenance（P14）：产物首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=false`，
#     次行 `GENERATED_AT_HEAD=<sha>`；锚点 = 本单 fix commit（FIX_REF 可覆盖）。
#   * 红样只在工作树内临时改动 brand.go，结束（含失败路径）必定恢复并校验无残留 diff。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|--dry-run|dry-run) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2955
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"
mkdir -p "$OUT_DIR" "$REPO/tmp"

# 一次性 PostgreSQL（#2341 口径：绝不使用共享 dev/生产库）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_2955}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-$TUNELOOP_DB}"
# NewIAMService log.Fatal()s without credentials; the endpoint under test never calls IAM.
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2955}"

if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
export TMPDIR GOCACHE

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2

BRAND_GO="$REPO/backend/handlers/brand.go"
BRAND_GO_BACKUP="$WORK/brand.go.orig"
cp "$BRAND_GO" "$BRAND_GO_BACKUP" 2>/dev/null || true

restore_brand_go() {
  if [ -f "$BRAND_GO_BACKUP" ] && ! cmp -s "$BRAND_GO_BACKUP" "$BRAND_GO"; then
    cp "$BRAND_GO_BACKUP" "$BRAND_GO"
  fi
}
cleanup() {
  restore_brand_go
  rm -rf "$WORK"
}
trap cleanup EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

go_backend() { # go_backend <args...>
  ( cd "$REPO/backend" && heavy go "$@" )
}

require_tokens() { # <log> <token...>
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

FIX_REF="${FIX_REF:-$(git rev-parse HEAD)}"
FIX_SHA="$(git rev-parse "$FIX_REF")"
FIX_SHORT="$(git rev-parse --short "$FIX_REF")"
HEAD_SHA="$(git rev-parse HEAD)"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

if [ "$DIRTY" = "true" ]; then
  echo "EVIDENCE_DIRTY: working tree has uncommitted changes outside $EVIDENCE_DIR — commit the fix first, then regenerate evidence" >&2
  exit 1
fi

provenance() {
  echo "$PROV"
  echo "GENERATED_AT_HEAD=$HEAD_SHA"
}

if [ "$MODE" = "--dry-run" ] || [ "$MODE" = "dry-run" ]; then
  cat <<EOF
DRY_RUN=true
ISSUE=$ISSUE
REPO=$REPO
DSN=host=$POSTGRES_HOST port=$POSTGRES_PORT user=$POSTGRES_USER dbname=$TUNELOOP_DB
PROVENANCE=$PROV
r1: go test . -run '^TestBrandConfig2955_RouteWired$' -v  (backend, setupAPIRoutes + 一次性 PG)
r2: go test . -run '^TestBrandConfig2955_Contract$' -v  + 红样（brand.go: toBrandConfigResponse(config) -> config）
r3: go build ./... ; go vet ./handlers ; go test ./... -run '^$' ; api-endpoint-check --check <仅该端点>
EOF
  exit 0
fi

RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    provenance
    if ! go_backend test . -run '^TestBrandConfig2955_RouteWired$' -count=1 -v > "$LOG" 2>&1; then
      echo "TEST_EXIT=1"
      cat "$LOG"
      exit 1
    fi
    cat "$LOG"
    if ! require_tokens "$LOG" \
        "ROUTES_HAS_BRAND=1" "HTTP_STATUS=200" "CODE=20000" "DATA_KEYS=4" "DEFAULT_BRAND_NAME=TuneLoop"; then
      exit 1
    fi
    echo "TEST_EXIT=0"
    ;;

  r2)
    provenance
    if ! go_backend test . -run '^TestBrandConfig2955_Contract$' -count=1 -v > "$LOG" 2>&1; then
      echo "GREEN_TEST_EXIT=1"
      cat "$LOG"
      exit 1
    fi
    cat "$LOG"
    if ! require_tokens "$LOG" "UNKNOWN_FALLBACK=1" "PRO_BRAND_NAME=TuneLoop Pro" "ID_KEY_ABSENT=1"; then
      exit 1
    fi
    echo "GREEN_TEST_EXIT=0"

    # --- 红样：响应改回直出结构体（含 id），契约断言必须 FAIL ---
    python3 - "$BRAND_GO" <<'PY'
import sys
path = sys.argv[1]
src = open(path).read()
needle = '"data": toBrandConfigResponse(config),'
assert needle in src, "red-sample anchor missing in brand.go"
open(path, "w").write(src.replace(needle, '"data": config,', 1))
PY
    if [ $? -ne 0 ]; then
      echo "RED_PATCH_FAILED=1"
      exit 1
    fi
    red_id_key_present=0
    grep -Fq -- '"data": config,' "$BRAND_GO" && red_id_key_present=1
    echo "RED_ID_KEY_PRESENT=$red_id_key_present"

    RED_LOG="$WORK/r2-red.log"
    red_rc=0
    go_backend test . -run '^TestBrandConfig2955_Contract$' -count=1 -v > "$RED_LOG" 2>&1 || red_rc=$?
    restore_brand_go
    grep -E '^(--- FAIL|FAIL)' "$RED_LOG" | head -5 || true
    echo "RED_TEST_EXIT=$red_rc"

    if [ "$red_id_key_present" != "1" ] || [ "$red_rc" = "0" ]; then
      echo "ASSERT_FAIL: red sample must expose id and fail the contract test" >&2
      exit 1
    fi
    if ! git diff --quiet -- "$BRAND_GO"; then
      echo "ASSERT_FAIL: brand.go not restored after red sample" >&2
      exit 1
    fi
    echo "BRAND_GO_RESTORED=1"
    ;;

  r3)
    provenance
    build_rc=0
    go_backend build ./... > "$WORK/r3-build.log" 2>&1 || build_rc=$?
    echo "BUILD_EXIT=$build_rc"
    tail -5 "$WORK/r3-build.log" || true

    vet_rc=0
    go_backend vet ./handlers > "$WORK/r3-vet.log" 2>&1 || vet_rc=$?
    echo "VET_EXIT=$vet_rc"
    tail -5 "$WORK/r3-vet.log" || true

    smoke_rc=0
    go_backend test ./... -run '^$' -count=1 > "$WORK/r3-smoke.log" 2>&1 || smoke_rc=$?
    echo "COMPILE_SMOKE_EXIT=$smoke_rc"
    tail -5 "$WORK/r3-smoke.log" || true

    ENDPOINT_DOC="$WORK/brand-endpoint.txt"
    printf 'GET /api/common/brand-config\n' > "$ENDPOINT_DOC"
    endpoint_rc=0
    endpoint_out="$(bash "$REPO/scripts/api-endpoint-check.sh" --check "$ENDPOINT_DOC" 2>&1)" || endpoint_rc=$?
    printf '%s\n' "$endpoint_out"
    ok=0 unknown=0 total=0
    if printf '%s\n' "$endpoint_out" | grep -Fq 'OK=1 UNKNOWN=0 TOTAL=1'; then
      ok=1; unknown=0; total=1
    else
      unknown=1
    fi
    echo "ENDPOINT_OK=$ok"
    echo "ENDPOINT_UNKNOWN=$unknown"
    echo "ENDPOINT_TOTAL=$total"
    echo "ENDPOINT_CHECK_EXIT=$endpoint_rc"

    if [ "$build_rc" != "0" ] || [ "$vet_rc" != "0" ] || [ "$smoke_rc" != "0" ] || [ "$ok" != "1" ]; then
      echo "ASSERT_FAIL: build/vet/smoke/endpoint gate not green" >&2
      exit 1
    fi
    ;;

  *)
    echo "unknown mode $MODE" >&2
    exit 2
    ;;
esac

exit "$RC"
