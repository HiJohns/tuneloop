#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2755.sh — Evidence Contract 执行器（#2755 `--site-name-drift` CLI 生产入口）
#
# 用法：bash scripts/verify-2755.sh [--issue N] <r1|r2> [<row> ...]
#
#   --issue N  证据归属 Issue（默认 2755）。同时决定 EDIR / provenance commit，
#              使产物落到 docs/evidence/<N>/ 且 commit 指向该单 `fix(issue-<N>)`。
#   多行       依次执行，逐行打印 `<row>: PASS|FAIL`；任一行失败 → 整体 exit 1。
#
#   r1 → docs/evidence/<N>/R1-drift-cli-e2e.txt （生产入口端到端：正常/分页/空/500/传输中断 + 静态接线）
#   r2 → docs/evidence/<N>/R2-build.txt        （go build ./... + gofmt + 编译冒烟）
#
# 每份产物首行为 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2755
#
# 注：默认库名用本单专属 `tuneloop_test_2755`（计划 Input Truth 里的 `tuneloop_test_local`
# 是 analyze 期的共享库名；共享库会被其它并发节点 DROP，导致用例 skip → token 缺失）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="74e8630adb474e10e67f8b5a864bc30d3330a2f8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2755
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --issue) ISSUE="${2:-}"; shift 2 ;;
    --issue=*) ISSUE="${1#*=}"; shift ;;
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-2]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: $0 [--issue N] <r1|r2> [<row> ...]" >&2
      exit 2 ;;
  esac
done
[[ "$ISSUE" =~ ^[0-9]+$ ]] || { echo "ERROR: --issue must be numeric" >&2; exit 2; }
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 [--issue N] <r1|r2> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
resolve_pinned_commit() { # <pin> <issue> <default_issue>
  local pin="$1" issue="$2" default_issue="$3" json commit
  if [ "$issue" = "$default_issue" ]; then
    printf '%s\n' "$pin"
    return 0
  fi
  json="docs/evidence/$issue/evidence.json"
  commit="$(sed -n 's/^[[:space:]]*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$json" 2>/dev/null | head -1)"
  if [ -z "$commit" ]; then
    echo "ERROR: issue $issue has no pinned commit in $json; set COMMIT=<40-hex>" >&2
    return 2
  fi
  printf '%s\n' "$commit"
}
if [ -z "${COMMIT:-}" ]; then
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$ISSUE" "2755")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/home/coder/bin:/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2755}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
# 宿主 /tmp 是 tmpfs：构建临时目录放到仓库 tmp/ 下（不进 git）。
export TMPDIR="${TMPDIR:-$ROOT/tmp/gotmp-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$ROOT/tmp/gotmp-$ISSUE}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$EDIR" "$TMPDIR" "$GOTMPDIR" "$ROOT/tmp"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local changed
  changed="$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence" ":(exclude)tmp" 2>/dev/null)"
  if [ -n "$changed" ]; then echo true; else echo false; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"
  printf '# tree=%s generated_at=%s\n' "$(git rev-parse HEAD)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

write_artifact() { # row-file content-file
  local out="$EDIR/$1" body="$2"
  { provenance; cat "$body"; } > "$out"
  echo "artifact=$out"
}

WORK="$(mktemp -d "$ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BOOL() { if [ "$1" = "1" ]; then echo 1; else echo 0; fi; }

# 测试库是 scratch 夹具的前置条件（计划 Input Truth 把「测试库可用」列为 preflight）。
# 本机共享测试库会被并发节点 / 清理任务 DROP，导致用例 skip → token 缺失（假红）。
# 因此在 r1 前显式确保本单专属空库存在：只 CREATE DATABASE（不建表、不写记录），
# 表由测试夹具在自己的 scratch schema 内创建并在 t.Cleanup 中 DROP。
ensure_test_db() { # out-file
  local gen="$ROOT/tmp/dbensure-$ISSUE"
  mkdir -p "$gen"
  cat > "$gen/main.go" <<'GOEOF'
package main

import (
	"database/sql"
	"fmt"
	"os"

	_ "github.com/lib/pq"
)

func main() {
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=postgres sslmode=disable",
		os.Getenv("POSTGRES_HOST"), os.Getenv("POSTGRES_PORT"),
		os.Getenv("POSTGRES_USER"), os.Getenv("POSTGRES_PASSWORD"))
	name := os.Getenv("TUNELOOP_TEST_DB")
	db, err := sql.Open("postgres", dsn)
	if err != nil {
		fmt.Println("DB_PROBE_EXIT=1")
		return
	}
	defer db.Close()
	var exists bool
	if err := db.QueryRow("select exists(select 1 from pg_database where datname=$1)", name).Scan(&exists); err != nil {
		fmt.Println("DB_PROBE_EXIT=1")
		return
	}
	if exists {
		fmt.Println("DB_PRESENT=1")
		fmt.Println("DB_PROBE_EXIT=0")
		return
	}
	if _, err := db.Exec("CREATE DATABASE " + `"` + name + `"`); err != nil {
		fmt.Printf("DB_CREATE_ERROR=%v\n", err)
		fmt.Println("DB_PROBE_EXIT=1")
		return
	}
	fmt.Println("DB_CREATED=1")
	fmt.Println("DB_PROBE_EXIT=0")
}
GOEOF
  ( cd "$ROOT/backend" && PATH="/home/coder/bin:/usr/local/go/bin:$PATH" go run "../tmp/dbensure-$ISSUE/main.go" 2>&1 ) | tee -a "$1"
}

row_r1() {
  local out="$WORK/r1.out"
  : > "$out"
  ensure_test_db "$out"
  local regex='^(TestSiteNameDriftCLI2755_.*|TestSiteNameDriftCLIFlagWired_2755)$'
  ( cd backend && run_heavy go test ./services -run "$regex" -count=1 -v ) > "$WORK/r1.raw" 2>&1
  local rc=$?
  echo "GO_TEST_EXIT=$rc" >> "$out"
  echo "TEST_DB=$TUNELOOP_TEST_DB" >> "$out"

  # 逐项 token：只在对应断言通过时才会打印出期望值。
  local token
  for token in \
    E2E_DRIFT_NORMAL_EXIT=0 \
    E2E_DRIFT_NORMAL_SITE_ROWS=1 \
    E2E_DRIFT_NORMAL_MERCHANT_ROWS=1 \
    E2E_DRIFT_NORMAL_VERBATIM=1 \
    E2E_DRIFT_NORMAL_EXCLUDED=1 \
    E2E_DRIFT_PAGE_REQUESTS=2 \
    E2E_DRIFT_PAGE_HIT=1 \
    E2E_DRIFT_PAGE_EXIT=0 \
    E2E_DRIFT_EMPTY_EXIT=0 \
    E2E_DRIFT_EMPTY_LINES=2 \
    E2E_DRIFT_ERR_EXIT=1 \
    E2E_DRIFT_ERR_5XX_EXPLICIT=1 \
    E2E_DRIFT_ERR_TRANSPORT_EXPLICIT=1 \
    E2E_DRIFT_ERR_NO_SILENT_SUCCESS=1 \
    E2E_DRIFT_CASES=5 \
    E2E_DRIFT_FAIL=0 \
    DRIFT_CLI_FLAG_WIRED=1 \
    DRIFT_CLI_OLD_CALL_GONE=1 \
    DRIFT_CLI_READ_ONLY=1 ; do
    if grep -Fq -- "$token" "$WORK/r1.raw"; then
      echo "$token" >> "$out"
    else
      echo "MISSING_TOKEN=$token" >> "$out"
    fi
  done

  # 用例级结果（不得有 FAIL / SKIP，skip 会让 token 缺失从而判红，这里再显式记一次）。
  echo "GO_TEST_CASES=$(grep -cE '^--- PASS: TestSiteNameDriftCLI' "$WORK/r1.raw")" >> "$out"
  echo "GO_TEST_FAIL_CASES=$(grep -cE '^--- FAIL: TestSiteNameDriftCLI' "$WORK/r1.raw")" >> "$out"
  if grep -qE '^--- SKIP: TestSiteNameDriftCLI' "$WORK/r1.raw"; then
    echo "GO_TEST_SKIPPED=1" >> "$out"
  else
    echo "GO_TEST_SKIPPED=0" >> "$out"
  fi

  # 修前对照（红样锚点）：base 树没有可测 CLI 入口，只能靠重定向 os.Stdout 观察。
  local base
  base="${BASE_REF:-$(git merge-base "$COMMIT" origin/develop 2>/dev/null || true)}"
  if [ -n "$base" ] && git rev-parse --verify "$base^{commit}" >/dev/null 2>&1; then
    local base_cli base_old
    base_cli="$(git show "$base:backend/services/site_name_drift.go" 2>/dev/null | grep -c 'func RunSiteNameDriftCLI' || true)"
    base_old="$(git show "$base:backend/main.go" 2>/dev/null | grep -c 'services.RunSiteNameDriftReport(' || true)"
    echo "BASE_NO_CLI=$(BOOL "$([ "${base_cli:-0}" = "0" ] && echo 1 || echo 0)")" >> "$out"
    echo "BASE_OLD_CALL=$(BOOL "$([ "${base_old:-0}" -ge 1 ] && echo 1 || echo 0)")" >> "$out"
  else
    echo "BASE_NO_CLI=0" >> "$out"
    echo "BASE_OLD_CALL=0" >> "$out"
  fi

  local cases
  cases="$(sed -n 's/^GO_TEST_CASES=//p' "$out")"
  local fails
  fails="$(sed -n 's/^GO_TEST_FAIL_CASES=//p' "$out")"
  if [ "$rc" = "0" ] && [ "${cases:-0}" -eq 6 ] && [ "${fails:-1}" = "0" ] &&
     ! grep -q '^MISSING_TOKEN=' "$out"; then
    echo "R1_OK=1" >> "$out"
  else
    echo "R1_OK=0" >> "$out"
  fi

  # 失败明细（仅供审阅，不参与 token 判定）。
  {
    echo '--- filtered test output ---'
    grep -E '^(=== RUN|--- (PASS|FAIL|SKIP)|PASS|FAIL|ok )|_test\.go:[0-9]+:' "$WORK/r1.raw" | head -80
  } >> "$out"
  write_artifact "R1-drift-cli-e2e.txt" "$out"
  grep -q '^R1_OK=1$' "$out"
}

row_r2() {
  local out="$WORK/r2.out"
  : > "$out"

  ( cd backend && run_heavy go build ./... ) > "$WORK/r2-build.log" 2>&1
  local build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$out"

  local fmt_out
  fmt_out="$(gofmt -l backend/main.go backend/services/site_name_drift.go backend/services/site_name_drift_cli_2755_test.go 2>&1)"
  local fmt_count=0
  [ -n "$fmt_out" ] && fmt_count="$(printf '%s\n' "$fmt_out" | wc -l | tr -d ' ')"
  echo "GOFMT_DIFF=$fmt_count" >> "$out"
  [ -n "$fmt_out" ] && printf 'gofmt_list: %s\n' "$fmt_out" >> "$out"

  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$WORK/r2-smoke.log" 2>&1
  local smoke_rc=$?
  echo "COMPILE_SMOKE_EXIT=$smoke_rc" >> "$out"

  if [ "$build_rc" = "0" ] && [ "$fmt_count" = "0" ] && [ "$smoke_rc" = "0" ]; then
    echo "R2_OK=1" >> "$out"
  else
    echo "R2_OK=0" >> "$out"
  fi

  {
    echo '--- build tail ---'
    tail -5 "$WORK/r2-build.log"
    echo '--- compile smoke tail ---'
    tail -5 "$WORK/r2-smoke.log"
  } >> "$out"
  write_artifact "R2-build.txt" "$out"
  grep -q '^R2_OK=1$' "$out"
}

overall=0
for ROW in "${ROWS[@]}"; do
  case "$ROW" in
    r1) row_r1 ;;
    r2) row_r2 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then
    echo "$ROW: PASS"
  else
    echo "$ROW: FAIL"
    overall=1
  fi
done
exit "$overall"
