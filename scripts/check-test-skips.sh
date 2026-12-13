#!/usr/bin/env bash
# check-test-skips.sh — 禁止新增「无条件占位 skip」守卫（#3358 D1）
#
# 判据（默认扫描 <root>/handlers/*_test.go）：
#   一条 `t.Skip(...)` / `t.Skipf(...)` 只有在下列任一条件下才算「有守卫」：
#     1. 所在函数名匹配 ^skipIf[A-Za-z0-9_]*$                  → GUARDED
#     2. 向上最近一条缩进更小的非空非注释行以 `if ` / `else` / `} else` 开头
#                                                              → GUARDED
#     3. 该行或上一行含 `// test-skip:allow <reason>`           → ALLOWED
#     4. `<relpath>:<func>` 命中 baseline（--baseline-file 或内嵌 BASELINE）
#                                                              → BASELINED
#     5. 其余                                                    → VIOLATION
#
# 说明（#2852 D1）：静态扫描**不接入** pre-ready / gate，只作为仓库内可执行清单，
# 由本单命令与后续人工 / 计划步骤调用。
#
# Usage:
#   bash scripts/check-test-skips.sh [--root <dir>] [--baseline-file <file>] [--list]
#     --root <dir>          扫描 <dir>/handlers/*_test.go（默认 <repo>/backend）
#     --baseline-file <f>   逐行 file:func 形式（`#` 开头为注释）
#     --list                打印扫描根与内嵌 baseline 后退出
#
# Output（机器可判定）：
#   SCANNED=<files>  SKIPS=<n>  GUARDED=<n>  ALLOWED=<n>  BASELINED=<n>  VIOLATIONS=<n>
#   VIOLATION:<relpath>:<line>:<reason>（每个违规一行）
#   RESULT: PASS|FAIL
# Exit: 0 无违规 / 1 有违规 / 2 参数或环境错误（根不存在、无 handlers/、扫不到测试文件）
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

ROOT_DIR=""
LIST_ONLY=0
BASELINE_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "ERROR:--root requires a value" >&2; exit 2; }; ROOT_DIR="$2"; shift 2 ;;
    --baseline-file) [ $# -ge 2 ] || { echo "ERROR:--baseline-file requires a value" >&2; exit 2; }; BASELINE_FILE="$2"; shift 2 ;;
    --list) LIST_ONLY=1; shift ;;
    -h|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ERROR:unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -n "$ROOT_DIR" ] || ROOT_DIR="$REPO_ROOT/backend"

# 内嵌 baseline：S1 期间登记 15 处待退役/改写（retire 10 + rewrite 5），
# Stage 2 完成后清空为 0。禁止新增条目（新增 = 新的无条件 skip）。
BASELINE=()

if [ "$LIST_ONLY" = "1" ]; then
  echo "ROOT=$ROOT_DIR"
  echo "BASELINE=${#BASELINE[@]}"
  printf 'BASELINE_ENTRY:%s\n' "${BASELINE[@]}"
  exit 0
fi

[ -d "$ROOT_DIR" ] || { echo "ERROR:root not found: $ROOT_DIR" >&2; exit 2; }
[ -d "$ROOT_DIR/handlers" ] || { echo "ERROR:no handlers/ directory under: $ROOT_DIR" >&2; exit 2; }
if [ -n "$BASELINE_FILE" ] && [ ! -r "$BASELINE_FILE" ]; then
  echo "ERROR:baseline file not readable: $BASELINE_FILE" >&2
  exit 2
fi
cd "$ROOT_DIR" || { echo "ERROR:cannot cd to: $ROOT_DIR" >&2; exit 2; }

mapfile -t FILES < <(find handlers -maxdepth 1 -type f -name '*_test.go' | LC_ALL=C sort)
if [ "${#FILES[@]}" -eq 0 ]; then
  echo "ERROR:no *_test.go found under $(pwd)/handlers (wrong --root?)" >&2
  exit 2
fi

# 唯一分类实现（禁止复制到 pre-ready / 其它脚本）。
scan_file() { # <relpath>
  awk -v rel="$1" -v baselinefile="$BASELINE_FILE" '
    function indent_of(s,   i, c) {
      i = 0
      while (i < length(s)) {
        c = substr(s, i + 1, 1)
        if (c == " " || c == "\t") i++; else break
      }
      return i
    }
    function funcname(s,   rest, p) {
      rest = substr(s, 6)
      if (rest ~ /^\(/) {
        p = index(rest, ")")
        if (p > 0) rest = substr(rest, p + 1)
      }
      sub(/^[ \t]+/, "", rest)
      if (match(rest, /^[A-Za-z0-9_]+/) == 0) return ""
      return substr(rest, 1, RLENGTH)
    }
    BEGIN {
      nb = 0
      if (baselinefile != "") {
        while ((getline b < baselinefile) > 0) {
          sub(/\r$/, "", b)
          if (b == "" || b ~ /^[ \t]*#/) continue
          baselist[++nb] = b
        }
        close(baselinefile)
      }
    }
    {
      lines[NR] = $0
      ind[NR] = indent_of($0)
    }
    END {
      for (i = 1; i <= NR; i++) {
        l = lines[i]
        t = l
        sub(/^[ \t]+/, "", t)
        if (t ~ /^\/\//) continue
        if (l !~ /(^|[^A-Za-z0-9_.])t\.Skipf?[ \t]*\(/) continue

        fn = ""
        for (j = i; j >= 1; j--) {
          if (lines[j] ~ /^func /) { fn = funcname(lines[j]); break }
        }

        cls = "VIOLATION"
        reason = "unguarded-skip"
        if (fn ~ /^skipIf[A-Za-z0-9_]*$/) {
          cls = "GUARDED"; reason = "skipIf-helper"
        } else {
          p = 0
          for (j = i - 1; j >= 1; j--) {
            s = lines[j]
            u = s
            sub(/^[ \t]+/, "", u)
            if (u == "") continue
            if (u ~ /^\/\//) continue
            if (ind[j] < ind[i]) { p = j; break }
          }
          if (p > 0) {
            u = lines[p]
            sub(/^[ \t]+/, "", u)
            if (u ~ /^if[ \t(]/ || u ~ /^else([ \t{]|$)/ || u ~ /^\}[ \t]*else[ \t{]/) {
              cls = "GUARDED"; reason = "conditional-guard"
            }
          }
          if (cls != "GUARDED") {
            if (l ~ /test-skip:allow/ || (i > 1 && lines[i - 1] ~ /test-skip:allow/)) {
              cls = "ALLOWED"; reason = "allow-marker"
            } else if (nb > 0) {
              key = rel ":" fn
              for (k = 1; k <= nb; k++) {
                if (baselist[k] == key) { cls = "BASELINED"; reason = "baseline"; break }
              }
            }
          }
        }
        printf "%d\t%s\t%s\n", i, cls, reason
      }
    }
  ' "$1"
}

scanned="${#FILES[@]}"
skips=0
guarded=0
allowed=0
baselined=0
viol=0

for f in "${FILES[@]}"; do
  while IFS=$'\t' read -r line cls reason; do
    [ -n "${line:-}" ] || continue
    skips=$((skips + 1))
    case "$cls" in
      GUARDED) guarded=$((guarded + 1)) ;;
      ALLOWED) allowed=$((allowed + 1)) ;;
      BASELINED) baselined=$((baselined + 1)) ;;
      *) echo "VIOLATION:$f:$line:$reason"; viol=$((viol + 1)) ;;
    esac
  done < <(scan_file "$f")
done

echo "SCANNED=$scanned"
echo "SKIPS=$skips"
echo "GUARDED=$guarded"
echo "ALLOWED=$allowed"
echo "BASELINED=$baselined"
echo "VIOLATIONS=$viol"

if [ "$viol" -gt 0 ]; then
  echo "RESULT: FAIL"
  echo "ERROR: 发现无条件占位 skip（改为条件守卫 / skipIf* helper / 删除占位用例；确需保留时加 // test-skip:allow <reason>）：" >&2
  exit 1
fi
echo "RESULT: PASS"
exit 0
