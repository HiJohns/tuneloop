#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2954.sh — 证据生成器（#2954 删除死 handler `GetSites`）
#
# 用法：bash scripts/verify-2954.sh <r1|r2>
#   r1  docs/evidence/2954/R1-dead-handler-removed.txt    删除生效 + 检测器红样
#   r2  docs/evidence/2954/R2-build-gate-unchanged.txt    构建/vet/编译冒烟 + 手写绑定闸零变化
#
# 约定（Accepted Plan Rev.1）：
#   * 只删 `backend/handlers/api.go` 的 `GetSites`（3 行）；不改路由/文档/基线（D2/D3）。
#   * 重命令（go build / vet / test）经 heavy-run.sh 取锁，锁只覆盖单条命令。
#   * Provenance（P14）：首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=false`，次行 `GENERATED_AT_HEAD=<sha>`。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|--dry-run|dry-run) ;;
  *) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2954
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
# 锁目录走 scripts/lock-dir.sh 的唯一解析（cron 与交互会话必须同目录）；--dir 仅作显式覆盖。
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

# 编译冒烟 `go test ./... -run '^$'` 会执行 handlers 的 TestMain（需要一次性 PG），
# 与 #2934/#2955/#2958 同口径：127.0.0.1:15433 + 本单独立测试库。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2954}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2954}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() { if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi; }
go_backend() { ( cd "$REPO/backend" && heavy go "$@" ); }
metric() { sed -n "s/^$2=\([0-9][0-9]*\)$/\1/p" "$1" | head -1; }
presence() { if grep -Eq "$2" "$1"; then echo 1; else echo 0; fi; }

FIX_REF="${FIX_REF:-$(git rev-parse HEAD)}"
FIX_SHA="$(git rev-parse "$FIX_REF")"
FIX_SHORT="$(git rev-parse --short "$FIX_REF")"
HEAD_SHA="$(git rev-parse HEAD)"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
if [ "$DIRTY" = "true" ]; then
  echo "EVIDENCE_DIRTY: uncommitted changes outside $EVIDENCE_DIR — commit the fix first" >&2
  exit 1
fi
provenance() { echo "$PROV"; echo "GENERATED_AT_HEAD=$HEAD_SHA"; }

if [ "$MODE" = "--dry-run" ] || [ "$MODE" = "dry-run" ]; then
  cat <<EOF
DRY_RUN=true
ISSUE=$ISSUE
PROVENANCE=$PROV
r1: GetSites symbol scan (repo vs red fixture)
r2: go build ./... ; go vet ./handlers ; go test ./... -run '^\$' ; scan-bind-code.sh --report
EOF
  exit 0
fi

case "$MODE" in
  r1)
    provenance
    fixture="$WORK/red-symbol-fixture.go"
    cat > "$fixture" <<'GOFIX'
package fixture

// #2954 red-symbol fixture: the removed handler and its only reference shape.

func GetSites(c interface{ File(string) }) {
	c.File("data/sites.json")
}

var ref = handlers.GetSites
GOFIX
    api_present=0; [ -f backend/handlers/api.go ] && api_present=1
    defs=$(presence backend/handlers/api.go '^func GetSites\(')
    refs=$(grep -rn 'handlers\.GetSites\b' backend 2>/dev/null | wc -l | tr -d ' ')
    red_defs=$(presence "$fixture" '^func GetSites\(')
    red_refs=$(presence "$fixture" 'handlers\.GetSites\b')

    echo "GETSITES_DEFS=$defs"
    echo "HANDLERS_GETSITES_REFS=$refs"
    echo "API_GO_PRESENT=$api_present"
    echo "RED_DETECT_DEFS=$red_defs"
    echo "RED_DETECT_REFS=$red_refs"

    if [ "$defs" != "0" ] || [ "$refs" != "0" ] || [ "$api_present" != "1" ] \
       || [ "$red_defs" != "1" ] || [ "$red_refs" != "1" ]; then
      echo "ASSERT_FAIL: removal or red detector contract violated" >&2
      exit 1
    fi
    ;;

  r2)
    provenance
    build_rc=0; go_backend build ./... > "$WORK/build.log" 2>&1 || build_rc=$?
    vet_rc=0; go_backend vet ./handlers > "$WORK/vet.log" 2>&1 || vet_rc=$?
    smoke_rc=0; go_backend test ./... -run '^$' -count=1 > "$WORK/smoke.log" 2>&1 || smoke_rc=$?
    echo "BUILD_EXIT=$build_rc"
    echo "VET_EXIT=$vet_rc"
    echo "COMPILE_SMOKE_EXIT=$smoke_rc"

    report="$WORK/report.txt"
    bash scripts/scan-bind-code.sh --report > "$report" 2>&1 || true
    sites=$(metric "$report" HANDWRITTEN_BIND_SITES)
    miss=$(metric "$report" BASELINE_MISS)
    unres=$(metric "$report" UNRESOLVED)
    rows=$(grep -cv '^#\|^$' docs/ops/bind-handwritten-baseline.txt)
    echo "HANDWRITTEN_BIND_SITES=$sites"
    echo "BASELINE_MISS=$miss"
    echo "UNRESOLVED=$unres"
    echo "BASELINE_ROW_COUNT=$rows"

    if [ "$build_rc" != "0" ] || [ "$vet_rc" != "0" ] || [ "$smoke_rc" != "0" ] \
       || [ "$sites" != "87" ] || [ "$miss" != "0" ] || [ "$unres" != "0" ] || [ "$rows" != "87" ]; then
      echo "ASSERT_FAIL: build or bind-gate metrics drifted" >&2
      tail -10 "$WORK/build.log" "$WORK/smoke.log" >&2 || true
      exit 1
    fi
    ;;
esac
exit 0
