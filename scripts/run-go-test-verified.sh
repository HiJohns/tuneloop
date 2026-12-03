#!/usr/bin/env bash
# run-go-test-verified.sh — 显式「跑 go test + 零用例守卫」入口（#2918 D2）。
#
# 用途：给 `go()` 包装器不可达的调用点（`env` / `command` / `sh -c` 子进程）与
# 未来新写的证据执行器使用。固定 `-count=1`，把输出 tee 到 `--artifact`（可选）或
# 临时日志，再由 `gtg_verify_log` 判定「这次到底跑了几个用例」。
#
# 用法
#   bash scripts/run-go-test-verified.sh --workdir backend --pkg ./handlers \
#       --selector '^TestFoo_2435$' [--verbose] [--artifact <path>] [--label L]
#   bash scripts/run-go-test-verified.sh --workdir backend --pkg ./... --compile-smoke
#
# 退出码：测试运行失败 或 守卫判定失败 → 非 0；两者都通过 → 0。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/go-test-guard.sh
. "$SCRIPT_DIR/go-test-guard.sh"

usage() {
  sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

WORKDIR="."
PKG=""
SELECTOR=""
ARTIFACT=""
LABEL="run-go-test-verified"
VERBOSE=0
COMPILE_SMOKE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --workdir) WORKDIR="${2:-}"; shift 2 ;;
    --pkg) PKG="${2:-}"; shift 2 ;;
    --selector) SELECTOR="${2:-}"; shift 2 ;;
    --artifact) ARTIFACT="${2:-}"; shift 2 ;;
    --label) LABEL="${2:-}"; shift 2 ;;
    --verbose) VERBOSE=1; shift ;;
    --compile-smoke) COMPILE_SMOKE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -n "$PKG" ] || { echo "ERROR: --pkg is required" >&2; exit 2; }
[ -d "$WORKDIR" ] || { echo "ERROR: --workdir not found: $WORKDIR" >&2; exit 2; }

args=(test "$PKG" -count=1)
if [ -n "$SELECTOR" ]; then
  args+=(-run "$SELECTOR")
fi
if [ "$VERBOSE" = "1" ]; then
  args+=(-v)
fi
if [ "$COMPILE_SMOKE" = "1" ]; then
  args+=(-run '^$')
fi

logdir="${GTG_LOG_DIR:-${TMPDIR:-/tmp}/gtg}"
mkdir -p "$logdir" 2>/dev/null || logdir="${TMPDIR:-/tmp}"
log="$(mktemp "$logdir/runner.XXXXXX.log" 2>/dev/null || true)"
[ -n "$log" ] || log="$logdir/runner.$$.log"

if [ -n "$ARTIFACT" ]; then
  mkdir -p "$(dirname "$ARTIFACT")" 2>/dev/null || true
  ( cd "$WORKDIR" && GTG_DISABLE=1 go "${args[@]}" ) 2>&1 | tee "$log" | tee -a "$ARTIFACT"
else
  ( cd "$WORKDIR" && GTG_DISABLE=1 go "${args[@]}" ) 2>&1 | tee "$log"
fi
rc=${PIPESTATUS[0]}

if [ "$COMPILE_SMOKE" = "1" ]; then
  printf 'ZERO_CASE_GUARD: exempt (compile-smoke)\n'
  rm -f "$log" 2>/dev/null || true
  exit "$rc"
fi

printf 'ZERO_CASE_GUARD_LOG=%s\n' "$log"
if ! gtg_verify_log "$log" "$LABEL"; then
  rc=1
fi
rm -f "$log" 2>/dev/null || true
exit "$rc"
