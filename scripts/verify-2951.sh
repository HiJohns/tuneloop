#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2951.sh — 证据生成器（#2951 删除未接线 mock handler `SyncUser`）
#
# 用法：bash scripts/verify-2951.sh <r1|r2|r3>
#   r1  docs/evidence/2951/R1-unrouted-removal.txt   符号/路由扫描 + 检测器红样
#   r2  docs/evidence/2951/R2-bind-gate.txt          手写绑定闸指标 + 基线红样（旧基线 → BASELINE_MISS=1）
#   r3  docs/evidence/2951/R3-build-regression.txt   构建/vet/编译冒烟 + 契约测试（14 例）+ 强度红样
#                                                    + --self-test + verify-2879.sh 计数同步
#
# 约定（Accepted Plan Rev.1）：
#   * 生产代码只删除 `backend/handlers/user.go`；闸门脚本 `scripts/scan-bind-code.sh` 零改动（D3）。
#   * 红样一律在临时检出（git archive HEAD → tmp/）上做，不污染工作树。
#   * 一次性 PG（POSTGRES_* 默认 127.0.0.1:15433 / tuneloop_user / trust；库名 tuneloop_test_2951）。
#   * Provenance（P14）：首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=false`，次行 `GENERATED_AT_HEAD=<sha>`。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|--dry-run|dry-run) ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2951
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"
mkdir -p "$OUT_DIR" "$REPO/tmp"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_2951}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-$TUNELOOP_DB}"

if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() { if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi; }
go_backend() { ( cd "$REPO/backend" && heavy go "$@" ); }

require_tokens() { # <log> <token...>
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"; done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; return 1; fi
}
metric() { sed -n "s/^$2=\([0-9][0-9]*\)$/\1/p" "$1" | head -1; }

# presence PATH PATTERN — 1 = 匹配存在，0 = 不存在。
#
# #2951 Round 1 audit Bug 1：旧实现 `grep -Eq "$2" "$1"` 对**目录**调用会返回 rc=2
# （`grep: <dir>: Is a directory`），而旧实现只看真/假 → 落到 else 输出 0，使
# SYNCUSER_DEFS / SYNCUSER_TYPES 在符号确实存在的树上也恒为 0（断言永不失败）。
# 现在：递归扫描（grep -r），并且把退出码语义写死——
#   rc=0 → 1，rc=1 → 0，rc>=2（目录误用/权限/正则错误）→ ASSERT_FAIL 并让整行失败。
PRESENCE_ERR=0
presence() {
  local path="$1" pattern="$2" rc=0
  grep -rEq -- "$pattern" "$path" 2>/dev/null || rc=$?
  case "$rc" in
    0) echo 1 ;;
    1) echo 0 ;;
    *)
      echo "ASSERT_FAIL: presence scanner error rc=$rc (path=$path pattern=$pattern)" >&2
      PRESENCE_ERR=1
      echo "SCAN_ERROR"
      ;;
  esac
}

# prefix_tree — 本单**修前**树：删除 `backend/handlers/user.go` 的那个提交的父提交。
# fixreview 在同一分支追加 fix commit 后，`<最新 fix>^` 已是「含修复」的树，
# 用它取修前样本会得到空的/已迁移的基线（R1 正向控制与 R2 基线红样都会失去鉴别力）。
prefix_tree() {
  local deletion
  deletion="$(git log --format=%H -1 --diff-filter=D -- backend/handlers/user.go)"
  [ -n "$deletion" ] || deletion="$FIX_SHA"
  git rev-parse "${deletion}^"
}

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
r1: symbol/route scan of repo vs red fixture
r2: scan-bind-code.sh --report + old baseline (BIND_BASELINE_FILE) red sample
r3: go build/vet/compile-smoke + go test ./handlers -run '^TestBindMigration2879' + red tree (client_error.go handwritten) + --self-test + verify-2879.sh counts
EOF
  exit 0
fi

case "$MODE" in
  r1)
    provenance
    # 红样/正向控制都用**目录**（与生产扫描同一条代码路径）：audit Bug 1 指出旧红样用的是
    # 单文件 fixture，红样通过并不能证明「对目录的生产扫描」有效。
    red_dir="$WORK/red-symbol-dir"
    clean_dir="$WORK/clean-dir"
    prefix_dir="$WORK/prefix-handlers"
    mkdir -p "$red_dir" "$clean_dir" "$prefix_dir"
    cat > "$red_dir/red-symbol-fixture.go" <<'GOFIX'
package fixture

// #2951 red-symbol fixture: the three shapes the remover must detect.

type SyncUserRequest struct{}
type SyncUserResponse struct{}

func SyncUser() {}

const route = "/api/user/sync"
GOFIX
    printf 'package fixture\n\n// nothing removed-invariant lives here.\nconst answer = 42\n' > "$clean_dir/clean-fixture.go"
    # 正向控制：把**修前**真实的 user.go 放进目录，目录扫描必须报 1（证明能发现回流的 handler）。
    # 修前树 = 删除 `backend/handlers/user.go` 的那个提交的父提交；fixreview 追加 fix commit 后
    # `<最新 fix>^` 已不含 user.go，拿它当修前样本会让正向控制恒为 0（无鉴别力）。
    prefix_sha="$(prefix_tree)"
    git show "${prefix_sha}:backend/handlers/user.go" > "$prefix_dir/user.go" 2>/dev/null || : > "$prefix_dir/user.go"
    user_go_present=0; [ -f backend/handlers/user.go ] && user_go_present=1
    defs=$(presence backend/handlers '^func SyncUser\(')
    types=$(presence backend/handlers '^type SyncUser(Request|Response) struct')
    refs=$(grep -rn 'handlers\.User\b' backend 2>/dev/null | wc -l | tr -d ' ')
    route=$(presence backend/main.go '"/user/sync"')
    red_defs=$(presence "$red_dir" '^func SyncUser\(')
    red_types=$(presence "$red_dir" '^type SyncUser(Request|Response) struct')
    red_route=$(presence "$red_dir" '/api/user/sync')
    clean_defs=$(presence "$clean_dir" '^func SyncUser\(')
    clean_types=$(presence "$clean_dir" '^type SyncUser(Request|Response) struct')
    prefix_defs=$(presence "$prefix_dir" '^func SyncUser\(')
    prefix_types=$(presence "$prefix_dir" '^type SyncUser(Request|Response) struct')

    echo "USER_GO_PRESENT=$user_go_present"
    echo "SYNCUSER_DEFS=$defs"
    echo "SYNCUSER_TYPES=$types"
    echo "HANDLERS_USER_REFS=$refs"
    echo "ROUTE_USER_SYNC=$route"
    echo "RED_DETECT_DEFS=$red_defs"
    echo "RED_DETECT_TYPES=$red_types"
    echo "RED_DETECT_ROUTE=$red_route"
    echo "RED_CLEAN_DETECT_DEFS=$clean_defs"
    echo "RED_CLEAN_DETECT_TYPES=$clean_types"
    echo "PREFIX_POSITIVE_DEFS=$prefix_defs"
    echo "PREFIX_POSITIVE_TYPES=$prefix_types"
    echo "PREFIX_SOURCE_IS_PREFIX_TREE=$([ -s "$prefix_dir/user.go" ] && echo 1 || echo 0)"
    echo "SCANNER_ERROR=$PRESENCE_ERR"

    if [ "$PRESENCE_ERR" != "0" ] \
       || [ "$user_go_present" != "0" ] || [ "$defs" != "0" ] || [ "$types" != "0" ] || [ "$refs" != "0" ] || [ "$route" != "0" ] \
       || [ "$red_defs" != "1" ] || [ "$red_types" != "1" ] || [ "$red_route" != "1" ] \
       || [ "$clean_defs" != "0" ] || [ "$clean_types" != "0" ] \
       || [ "$prefix_defs" != "1" ] || [ "$prefix_types" != "1" ] \
       || [ "$( [ -s "$prefix_dir/user.go" ] && echo 1 || echo 0 )" != "1" ]; then
      echo "ASSERT_FAIL: removal or red/positive/clean detector contract violated" >&2
      exit 1
    fi
    ;;

  r2)
    provenance
    report="$WORK/report.txt"
    bash scripts/scan-bind-code.sh --report > "$report" 2>&1 || true
    sites=$(metric "$report" HANDWRITTEN_BIND_SITES)
    ok=$(metric "$report" HANDWRITTEN_OK)
    miss=$(metric "$report" BASELINE_MISS)
    diff=$(metric "$report" BASELINE_DIFF)
    unres=$(metric "$report" UNRESOLVED)
    amiss=$(metric "$report" ANCHOR_MISS)
    anew=$(metric "$report" ANCHOR_NEW)
    acov=$(metric "$report" ANCHOR_COVERED)
    new=$(metric "$report" HANDWRITTEN_NEW)
    row_absent=0; grep -Eq '^user\.go:SyncUser' docs/ops/bind-handwritten-baseline.txt || row_absent=1

    old_baseline="$WORK/baseline-old.txt"
    git show "$(prefix_tree):docs/ops/bind-handwritten-baseline.txt" > "$old_baseline"
    echo "BASELINE_PREFIX_TREE=$(prefix_tree)"
    red_report="$WORK/report-red.txt"
    BIND_BASELINE_FILE="$old_baseline" bash scripts/scan-bind-code.sh --report > "$red_report" 2>&1 || true
    red_miss=$(metric "$red_report" BASELINE_MISS)

    echo "HANDWRITTEN_BIND_SITES=$sites"
    echo "HANDWRITTEN_OK=$ok"
    echo "BASELINE_MISS=$miss"
    echo "BASELINE_DIFF=$diff"
    echo "UNRESOLVED=$unres"
    echo "ANCHOR_MISS=$amiss"
    echo "ANCHOR_NEW=$anew"
    echo "ANCHOR_COVERED=$acov"
    echo "HANDWRITTEN_NEW=$new"
    echo "BASELINE_ROW_ABSENT=$row_absent"
    echo "RED_BASELINE_MISS=$red_miss"

    if [ "$sites" != "87" ] || [ "$ok" != "14" ] || [ "$miss" != "0" ] || [ "$diff" != "14" ] \
       || [ "$unres" != "0" ] || [ "$amiss" != "0" ] || [ "$anew" != "14" ] || [ "$acov" != "93" ] \
       || [ "$new" != "0" ] || [ "$row_absent" != "1" ] || [ "$red_miss" != "1" ]; then
      echo "ASSERT_FAIL: bind gate metrics or red sample violated" >&2
      grep -E '^BASELINE_MISS' "$report" "$red_report" >&2 || true
      exit 1
    fi
    ;;

  r3)
    provenance
    build_rc=0; go_backend build ./... > "$WORK/build.log" 2>&1 || build_rc=$?
    vet_rc=0; go_backend vet ./handlers > "$WORK/vet.log" 2>&1 || vet_rc=$?
    smoke_rc=0; go_backend test ./... -run '^$' -count=1 > "$WORK/smoke.log" 2>&1 || smoke_rc=$?
    test_rc=0
    go_backend test ./handlers -run '^TestBindMigration2879' -count=1 -v > "$WORK/test.log" 2>&1 || test_rc=$?
    echo "BUILD_EXIT=$build_rc"
    echo "VET_EXIT=$vet_rc"
    echo "COMPILE_SMOKE_EXIT=$smoke_rc"
    echo "GO_TEST_EXIT=$test_rc"
    cat "$WORK/test.log" | grep -E '^(    |--- )' | grep -E 'BIND_|BIZ_' | sed 's/^ *//' || true

    # --- 强度红样：临时检出里把保留站点 client_error.go 回退为手写 40001 ---
    red="$WORK/red"
    mkdir -p "$red"
    git archive "$FIX_SHA" | tar -x -C "$red"
    python3 - "$red/backend/handlers/client_error.go" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
needle = 'c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})'
assert needle in s, "red anchor missing"
s = s.replace(needle, '_ = bindmsg.Message\n\t\tc.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": err.Error()})', 1)
open(p, "w").write(s)
PY
    red_rc=0
    ( cd "$red/backend" && TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB}_red" heavy go test ./handlers -run '^TestBindMigration2879' -count=1 -v > "$WORK/red.log" 2>&1 ) || red_rc=$?
    red_subtests_fail=0
    grep -Eq '^ *--- FAIL: TestBindMigration2879' "$WORK/red.log" && red_subtests_fail=1
    echo "RED_TEST_EXIT=$red_rc"
    echo "RED_BIND_SUBTESTS_FAIL=$red_subtests_fail"

    selftest_rc=0
    bash scripts/scan-bind-code.sh --self-test > "$WORK/selftest.log" 2>&1 || selftest_rc=$?
    echo "SELFTEST_EXIT=$selftest_rc"

    syntax_ok=0; bash -n scripts/verify-2879.sh && syntax_ok=1
    echo "VERIFY2879_SYNTAX_OK=$syntax_ok"
    echo "VERIFY2879_BIND_CASES_14=$(presence scripts/verify-2879.sh 'BIND_CASES 14')"
    echo "VERIFY2879_HANDWRITTEN_87=$(presence scripts/verify-2879.sh 'HANDWRITTEN_BIND_SITES 87')"
    echo "VERIFY2879_DELTA_14=$(presence scripts/verify-2879.sh 'DELTA_HANDWRITTEN_OK 14')"
    echo "VERIFY2879_SCOPE_GE_20=$(presence scripts/verify-2879.sh 'scope_ok" -ge 20')"

    if [ "$build_rc" != "0" ] || [ "$vet_rc" != "0" ] || [ "$smoke_rc" != "0" ] || [ "$test_rc" != "0" ] \
       || [ "$red_rc" = "0" ] || [ "$red_subtests_fail" != "1" ] || [ "$selftest_rc" != "0" ] \
       || [ "$syntax_ok" != "1" ]; then
      echo "ASSERT_FAIL: build/contract/red/selftest gate violated" >&2
      tail -20 "$WORK/test.log" >&2 || true
      exit 1
    fi
    ;;
esac
exit 0
