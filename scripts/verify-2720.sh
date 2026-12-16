#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2720.sh — 证据生成器（#2720 商户/中转改名入口的端点缺失夹具）
#
# 行定义（Accepted Plan #2720 / Decision Lock D1–D6）：
#   r1  商户两处入口（self + 平台）的 404 二分           → docs/evidence/2720/R1-merchant-rename-endpoint-missing.txt
#   r2  中转网点入口的 404 二分                         → docs/evidence/2720/R2-transit-rename-endpoint-missing.txt
#   r3  既有改名套件零翻转回归 + 构建/格式化/编译冒烟    → docs/evidence/2720/R3-regression-build.txt
#
# 用法：bash scripts/verify-2720.sh <r1|r2|r3>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ab79c69c265ade22e82fd34e20148738678fd106"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *) echo "usage: $0 <r1|r2|r3>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2720
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="/usr/local/go/bin:$HOME/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2720}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
# 构建缓存放 HOME（仓内 tmp/ 可能是 tmpfs，链接期会触发配额）。
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-2720}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/gobuild-2720}"
export GOCACHE="${GOCACHE:-$HOME/.cache/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

WORK="$(mktemp -d "$HOME/.cache/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

NAME=""; RC=0
LOG="$WORK/$MODE.log"; : > "$LOG"
ART="$OUT_DIR"

finish() {
  local name=$1
  local art="$ART/$name"
  { printf '%s\n%s\n' "$PROV" "# generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ) HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then echo "RESULT: FAIL ($MODE)" >&2; exit 1; fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

run_go_row() { # logfile run-regex
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$2" -count=1 -v -timeout 15m ) > "$1" 2>&1
}

case "$MODE" in
r1)
  NAME="R1-merchant-rename-endpoint-missing.txt"
  run_go_row "$WORK/go.log" '^TestMerchantRenameEndpointMissing_2720$'
  T=$?
  grep -E '^(ME_[A-Z_]+|R1_OK)=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" \
    'GO_TEST_EXIT=0' \
    'ME_SELF_EM_HTTP=500' 'ME_SELF_EM_CODE=50015' 'ME_SELF_EM_MSG_CANONICAL=1' \
    'ME_SELF_EM_LOCAL_NAME_UNCHANGED=1' 'ME_SELF_BIZ_HTTP=404' 'ME_SELF_BIZ_CODE=40400' \
    'ME_PLAT_EM_HTTP=500' 'ME_PLAT_EM_CODE=50015' 'ME_PLAT_BIZ_HTTP=404' 'ME_PLAT_BIZ_CODE=40400' \
    'ME_EM_UPSTREAM_LEAK=0' 'ME_EM_IAM_CALLS=1' 'ME_EM_LOG_ENDPOINT_MISSING=1' 'R1_OK=1'
  ;;

r2)
  NAME="R2-transit-rename-endpoint-missing.txt"
  run_go_row "$WORK/go.log" '^TestTransitRenameEndpointMissing_2720$'
  T=$?
  grep -E '^(TR_[A-Z_]+|R2_OK)=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" \
    'GO_TEST_EXIT=0' \
    'TR_EM_HTTP=500' 'TR_EM_CODE=50015' 'TR_EM_MSG_CANONICAL=1' 'TR_EM_UPSTREAM_LEAK=0' \
    'TR_EM_LOCAL_NAME_UNCHANGED=1' 'TR_EM_IAM_CALLS=1' 'TR_EM_LOG_ENDPOINT_MISSING=1' \
    'TR_BIZ_HTTP=404' 'TR_BIZ_CODE=40400' 'TR_BIZ_MSG_ORG_NOT_FOUND=1' 'R2_OK=1'
  ;;

r3)
  NAME="R3-regression-build.txt"
  # 既有改名套件（夹具旋钮零值必须字节等价）：商户 #2459 + 中转 #2674/#2677 + 网点 #2707。
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^(TestUpdateMerchant_.*|TestUpdateSelfMerchant_.*)$' -count=1 -timeout 15m ) > "$WORK/merchant.log" 2>&1
  MERCHANT=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^(TestNormalizeTransitName2674|TestCreateTransitName2674_.*|TestUpdateTransitName26(74|77)_.*)$' -count=1 -timeout 15m ) > "$WORK/transit.log" 2>&1
  TRANSIT=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestSiteRenameEndpointMissing_2707$' -count=1 -timeout 15m ) > "$WORK/site.log" 2>&1
  SITE=$?
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  BUILD=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^$' -count=1 -timeout 15m ) > "$WORK/smoke.log" 2>&1
  SMOKE=$?
  GOFMT_DIFF="$(cd "$REPO" && gofmt -l \
      backend/handlers/merchant_update_iam_first_2459_test.go \
      backend/handlers/transit_site_name_2674_test.go \
      backend/handlers/merchant_rename_endpoint_missing_2720_test.go \
      backend/handlers/transit_rename_endpoint_missing_2720_test.go | wc -l | tr -d ' ')"

  {
    echo "MERCHANT_2459_EXIT=$MERCHANT"
    echo "TRANSIT_2674_EXIT=$TRANSIT"
    echo "SITE_2707_EXIT=$SITE"
    echo "BUILD_EXIT=$BUILD"
    echo "GOFMT_DIFF=$GOFMT_DIFF"
    echo "COMPILE_SMOKE_EXIT=$SMOKE"
    tail -3 "$WORK/merchant.log"
    tail -3 "$WORK/transit.log"
    tail -3 "$WORK/site.log"
    tail -3 "$WORK/build.log"
    tail -3 "$WORK/smoke.log"
  } >> "$LOG"

  R3_OK=0
  [ "$MERCHANT" = "0" ] && [ "$TRANSIT" = "0" ] && [ "$SITE" = "0" ] \
    && [ "$BUILD" = "0" ] && [ "$GOFMT_DIFF" = "0" ] && [ "$SMOKE" = "0" ] && R3_OK=1
  echo "R3_OK=$R3_OK" >> "$LOG"
  [ "$R3_OK" = "1" ] || RC=1

  require_tokens "$LOG" \
    'MERCHANT_2459_EXIT=0' 'TRANSIT_2674_EXIT=0' 'SITE_2707_EXIT=0' \
    'BUILD_EXIT=0' 'GOFMT_DIFF=0' 'COMPILE_SMOKE_EXIT=0' 'R3_OK=1'
  ;;
esac

finish "$NAME"
