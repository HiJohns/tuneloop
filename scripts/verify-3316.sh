#!/usr/bin/env bash
# verify-3316.sh — evidence runner for #3316（测试夹具契约 + 守卫）
#
# Usage:
#   bash scripts/verify-3316.sh r1   # 守卫判断力红绿（tmp 夹具树）
#   bash scripts/verify-3316.sh r2   # 真实树放行 + grandfather 清单
#   bash scripts/verify-3316.sh r3   # AGENTS.md 契约段
#   bash scripts/verify-3316.sh r4   # 零 Go 行为变更 + handlers 编译冒烟
#   bash scripts/verify-3316.sh r1 r2 r3 r4
#
# 产物写入标准输出（由计划合同重定向到 docs/evidence/3316/<ROW>.txt）。
# token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账）。
set -uo pipefail

ISSUE=3316
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/docs/evidence/$ISSUE"
# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

GUARD="$SCRIPT_DIR/check-test-fixtures.sh"
DOC="$REPO_ROOT/AGENTS.md"

HEAVY="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() { # per-command host lock（#135）
  if [ "${VERIFY_3316_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY" ]; then
    "$@"
  else
    bash "$HEAVY" -- "$@"
  fi
}

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-4]) ROWS+=("$1"); shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4>..." >&2; exit 2 ;;
  esac
done
[ "${#ROWS[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3|r4>..." >&2; exit 2; }

guard_field() { # output-file key -> value（守卫的 NAME=value 行）
  sed -n "s/^$2=//p" "$1" | head -1
}

# ---------------------------------------------------------------------------
# R1 — 守卫判断力红绿（tmp 夹具树，不污染真实测试目录）
# ---------------------------------------------------------------------------
row_r1() {
  verify_lib_provenance "$ISSUE" || return 2

  local tree="$WORK/guard/backend"
  mkdir -p "$tree/handlers"

  # 违规样本：conn / ddl / truncate 各一
  cat > "$tree/handlers/planted_conn_test.go" <<'GO'
package handlers

import (
	"testing"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

func TestPlantedConn(t *testing.T) {
	if _, err := gorm.Open(postgres.Open("dsn"), &gorm.Config{}); err != nil {
		t.Fatal(err)
	}
}
GO
  cat > "$tree/handlers/planted_ddl_test.go" <<'GO'
package handlers

import (
	"testing"

	"gorm.io/gorm"
)

func TestPlantedDDL(t *testing.T) {
	var db *gorm.DB
	_ = db.Migrator().DropTable("users")
}
GO
  cat > "$tree/handlers/planted_truncate_test.go" <<'GO'
package handlers

import "testing"

func TestPlantedTruncate(t *testing.T) {
	var db interface{ Exec(string, ...interface{}) }
	_ = db.Exec("TRUNCATE TABLE users")
}
GO

  # 豁免样本：同一违规写法 + allow 标记
  cat > "$tree/handlers/allowed_conn_test.go" <<'GO'
package handlers

// fixture-guard:allow-conn —— 该文件验证 DSN 解析本身。

import (
	"testing"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

func TestAllowedConn(t *testing.T) {
	if _, err := gorm.Open(postgres.Open("dsn"), &gorm.Config{}); err != nil {
		t.Fatal(err)
	}
}
GO

  # 合规样本：走统一入口
  cat > "$tree/handlers/clean_test.go" <<'GO'
package handlers

import "testing"

func TestClean(t *testing.T) {
	db := setupPlantedFixture(t)
	_ = db
}
GO
  cat > "$tree/handlers/planned_setup_test.go" <<'GO'
package handlers

import (
	"testing"

	"gorm.io/gorm"
)

func setupPlantedFixture(t *testing.T) *gorm.DB {
	t.Helper()
	return nil
}
GO

  local red_out="$WORK/r1-red.txt" red_rc=0
  bash "$GUARD" --root "$tree" >"$red_out" 2>&1 || red_rc=$?

  local red_conn red_ddl red_trunc red_viol
  red_conn="$(guard_field "$red_out" CONN)"
  red_ddl="$(guard_field "$red_out" DDL)"
  red_trunc="$(guard_field "$red_out" TRUNCATE)"
  red_viol="$(guard_field "$red_out" VIOLATIONS)"

  # allow 标记文件与合规文件都不得出现在 VIOLATION 行
  local allowed_hits clean_hits
  allowed_hits="$(grep -c 'VIOLATION:.*allowed_conn_test.go' "$red_out" || true)"
  clean_hits="$(grep -c 'VIOLATION:.*\(clean_test.go\|planned_setup_test.go\)' "$red_out" || true)"
  [ -n "$allowed_hits" ] || allowed_hits=0
  [ -n "$clean_hits" ] || clean_hits=0
  local allowed_exempt=0
  [ "$allowed_hits" = "0" ] && allowed_exempt=1

  # 绿态：把三个违规样本改写成合规写法
  cat > "$tree/handlers/planted_conn_test.go" <<'GO'
package handlers

import (
	"testing"
	"tuneloop-backend/handlers/testfixtures"
)

func TestPlantedConn(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	_ = db
}
GO
  cat > "$tree/handlers/planted_ddl_test.go" <<'GO'
package handlers

import (
	"testing"
	"tuneloop-backend/handlers/testfixtures"
)

func TestPlantedDDL(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testfixtures.ResetTestDB(t)
	_ = db
}
GO
  cat > "$tree/handlers/planted_truncate_test.go" <<'GO'
package handlers

import (
	"testing"
	"tuneloop-backend/handlers/testfixtures"
)

func TestPlantedTruncate(t *testing.T) {
	testfixtures.ResetTestDB(t)
}
GO

  local green_out="$WORK/r1-green.txt" green_rc=0
  bash "$GUARD" --root "$tree" >"$green_out" 2>&1 || green_rc=$?
  local green_viol
  green_viol="$(guard_field "$green_out" VIOLATIONS)"
  [ -n "$green_viol" ] || green_viol=""

  echo "--- red run (tail) ---"
  grep -E '^(VIOLATION:|SCANNED=|CONN=|DDL=|TRUNCATE=|VIOLATIONS=|RESULT:)' "$red_out" || true
  echo "--- green run (tail) ---"
  grep -E '^(SCANNED=|CONN=|DDL=|TRUNCATE=|VIOLATIONS=|RESULT:)' "$green_out" || true
  echo "allowed_marker_hits=$allowed_hits clean_or_setup_hits=$clean_hits"

  verify_lib_emit "R1_RED_EXIT=$red_rc"
  verify_lib_emit "R1_RED_VIOLATIONS=$red_viol"
  verify_lib_emit "R1_RED_CONN=$red_conn"
  verify_lib_emit "R1_RED_DDL=$red_ddl"
  verify_lib_emit "R1_RED_TRUNCATE=$red_trunc"
  verify_lib_emit "R1_ALLOWED_EXEMPT=$allowed_exempt"
  verify_lib_emit "R1_CLEAN_HITS=$clean_hits"
  verify_lib_emit "R1_GREEN_EXIT=$green_rc"
  verify_lib_emit "R1_GREEN_VIOLATIONS=${green_viol:-0}"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R2 — 真实树放行 + grandfather 清单
# ---------------------------------------------------------------------------
row_r2() {
  verify_lib_provenance "$ISSUE" || return 2

  local out="$WORK/r2-real.txt" rc=0
  bash "$GUARD" >"$out" 2>&1 || rc=$?

  local real_conn real_ddl real_trunc real_viol scanned grandfather
  real_conn="$(guard_field "$out" CONN)"
  real_ddl="$(guard_field "$out" DDL)"
  real_trunc="$(guard_field "$out" TRUNCATE)"
  real_viol="$(guard_field "$out" VIOLATIONS)"
  scanned="$(guard_field "$out" SCANNED)"
  grandfather="$(guard_field "$out" GRANDFATHER)"

  local issue6=0 discovered=0 n
  n=0
  for f in handlers/error_copy_2771_test.go handlers/instrument_import_test.go \
           handlers/instrument_update_test.go handlers/user_staff_direct_2904_test.go \
           handlers/iam_orphan_ledger_2773_test.go handlers/promo_override_1863_test.go; do
    grep -qF -- "$f" "$GUARD" && n=$((n + 1))
  done
  [ "$n" = "6" ] && issue6=1
  grep -qF -- 'handlers/pc_idle_2456_test.go' "$GUARD" && discovered=1

  local comment=0
  grep -qF 'grandfather: 契约生效前存量' "$GUARD" && comment=1

  local scanned_ok=0
  case "$scanned" in ''|*[!0-9]*) scanned_ok=0 ;; *) [ "$scanned" -ge 300 ] && scanned_ok=1 ;; esac

  echo "--- real tree ---"
  grep -E '^(SCANNED=|GRANDFATHER=|CONN=|DDL=|TRUNCATE=|VIOLATIONS=|RESULT:)' "$out" || true
  echo "issue_listed_files=$n/6 discovered_ddl_file=$discovered"

  verify_lib_emit "R2_REAL_EXIT=$rc"
  verify_lib_emit "R2_REAL_VIOLATIONS=${real_viol:-0}"
  verify_lib_emit "R2_GRANDFATHER=${grandfather:-0}"
  verify_lib_emit "R2_ISSUE6_PRESENT=$issue6"
  verify_lib_emit "R2_DISCOVERED_PRESENT=$discovered"
  verify_lib_emit "R2_ALLOWLIST_COMMENT=$comment"
  verify_lib_emit "R2_SCANNED_MIN_OK=$scanned_ok"
  verify_lib_emit "R2_SCANNED=${scanned:-0}"
  # 三类规则在真实树上的命中（信息项，grandfather 生效时应为 0）
  verify_lib_emit "R2_CONN_HITS=${real_conn:-0}"
  verify_lib_emit "R2_DDL_HITS=${real_ddl:-0}"
  verify_lib_emit "R2_TRUNCATE_HITS=${real_trunc:-0}"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3 — AGENTS.md 契约段
# ---------------------------------------------------------------------------
row_r3() {
  verify_lib_provenance "$ISSUE" || return 2

  local section
  section="$(awk '/^## .*测试夹具契约/{f=1} f && /^## / && !/测试夹具契约/ && NR>1 {exit} f' "$DOC")"

  local rules=0
  for pat in '^1\. \*\*统一句柄' '^2\. \*\*禁止局部 DDL' '^3\. \*\*命名与清理' '^4\. \*\*自包含'; do
    printf '%s\n' "$section" | grep -qE "$pat" && rules=$((rules + 1))
  done

  local run_cmd=0 allow_marker=0 gf_table=0 no_new=0 scope=0
  printf '%s\n' "$section" | grep -qF 'bash scripts/check-test-fixtures.sh' && \
    printf '%s\n' "$section" | grep -qF -- '--root' && run_cmd=1
  printf '%s\n' "$section" | grep -qF 'fixture-guard:allow-conn' && allow_marker=1
  printf '%s\n' "$section" | grep -qF 'grandfather（契约生效前存量' && gf_table=1
  printf '%s\n' "$section" | grep -qF '禁止新增条目' && no_new=1
  printf '%s\n' "$section" | grep -qF 'backend/handlers/*_test.go' && scope=1

  echo "--- AGENTS 契约段（摘录） ---"
  printf '%s\n' "$section" | sed -n '1,6p'
  echo "rules=$rules run_cmd=$run_cmd allow_marker=$allow_marker gf_table=$gf_table no_new=$no_new scope=$scope"

  verify_lib_emit "R3_DOC_RULES=$rules"
  verify_lib_emit "R3_DOC_RUN_CMD=$run_cmd"
  verify_lib_emit "R3_DOC_ALLOW_MARKER=$allow_marker"
  verify_lib_emit "R3_DOC_GRANDFATHER_TABLE=$gf_table"
  verify_lib_emit "R3_DOC_NO_NEW_GRANDFATHER=$no_new"
  verify_lib_emit "R3_DOC_SCOPE=$scope"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4 — 零 Go 行为变更（diff 无 .go）+ handlers 编译冒烟
# ---------------------------------------------------------------------------
row_r4() {
  verify_lib_provenance "$ISSUE" || return 2

  local base=""
  if [ -f "$OUT_DIR/claim-base.json" ]; then
    base="$(sed -n 's/.*"base_sha"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$OUT_DIR/claim-base.json" | head -1)"
  fi
  [ -n "$base" ] || base="$(git -C "$REPO_ROOT" merge-base HEAD origin/develop 2>/dev/null || true)"
  [ -n "$base" ] || { echo "ERROR:cannot resolve baseline ref" >&2; return 2; }

  local go_changed
  go_changed="$(git -C "$REPO_ROOT" diff --name-only "$base"..HEAD -- 'backend' \
    | grep -c '\.go$' || true)"
  [ -n "$go_changed" ] || go_changed=0

  # 测试库按 verify-2497.sh:44-58 口径钉住（跨节点可复现，不依赖本机 .env / 节点名）。
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
  export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop}"
  mkdir -p "$REPO_ROOT/tmp/gobuild" "$REPO_ROOT/tmp/gocache" 2>/dev/null || true
  export TMPDIR="${TMPDIR:-$REPO_ROOT/tmp/gobuild}"
  export GOCACHE="${GOCACHE:-$REPO_ROOT/tmp/gocache}"

  local log="$WORK/r4-compile.log" rc=0
  ( cd "$REPO_ROOT/backend" && heavy go test ./handlers/... -run '^$' -count=1 ) >"$log" 2>&1 || rc=$?

  echo "baseline=$base"
  echo "backend_go_files_changed=$go_changed"
  echo "--- compile smoke (tail) ---"
  tail -n 8 "$log" || true

  verify_lib_emit "R4_GO_FILES_CHANGED=$go_changed"
  verify_lib_emit "R4_COMPILE_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

FAILED=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 || FAILED=1 ;;
    r2) row_r2 || FAILED=1 ;;
    r3) row_r3 || FAILED=1 ;;
    r4) row_r4 || FAILED=1 ;;
  esac
done
exit "$FAILED"
